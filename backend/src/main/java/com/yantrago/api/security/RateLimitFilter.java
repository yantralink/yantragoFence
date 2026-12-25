package com.yantrago.api.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.exception.PasswordResetException;
import io.github.bucket4j.Bandwidth;
import io.github.bucket4j.Bucket;
import io.github.bucket4j.ConsumptionProbe;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.time.Duration;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;

/**
 * SEC-06: Per-IP and per-user rate limiting using Bucket4j with bounded
 * expiring state.
 *
 * Fixes applied:
 * - Client IP resolved only through trusted proxies (TrustedProxyResolver).
 *   Spoofed X-Forwarded-For headers from untrusted sources are ignored.
 * - Loopback exemption removed: the loopback address is now a trusted
 *   proxy, so the real client IP is resolved from X-Forwarded-For. This
 *   means all external clients (arriving via nginx) are individually
 *   rate-limited by their real IP, not collectively skipped.
 * - Bounded bucket maps with TTL eviction to prevent memory exhaustion
 *   under attack.
 * - Separate pre-auth IP limit and post-auth user limit.
 * - Stricter login/refresh endpoint limits to prevent brute-force.
 * - 429 responses include Retry-After header.
 *
 * Filter ordering:
 * - This filter runs BEFORE JwtAuthFilter for the pre-auth IP limit and
 *   login/refresh brute-force limits.
 * - The post-auth per-user limit is handled by {@link PostAuthRateLimitFilter},
 *   which runs AFTER JwtAuthFilter so the SecurityContext is populated.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE + 10)
public class RateLimitFilter extends OncePerRequestFilter {
    private static final ObjectMapper ERROR_JSON = new ObjectMapper();

    @Value("${auth.password-reset.enabled:false}")
    private boolean recoveryEnabled;

    private static final Logger log = LoggerFactory.getLogger(RateLimitFilter.class);

    // Pre-auth IP limits (apply to all requests).
    // STOPGAP: the port-443 TLS stream proxy hides the real client IP, so nginx
    // forwards every request as 127.0.0.1 and this "per-IP" bucket is shared by
    // ALL users. At 100/min the whole userbase together could only make 100
    // requests per minute, so normal multi-user usage was throttled. Raised to
    // a high ceiling so it acts as a global traffic cap only; real per-IP
    // limiting is restored when the PROXY protocol work delivers client IPs.
    // Brute-force protection for auth endpoints is unaffected (login/refresh
    // keep their own strict buckets) and authenticated traffic is limited
    // per-user by PostAuthRateLimitFilter.
    private static final int IP_LIMIT_PER_MINUTE = 2000;

    // Post-auth user limits (apply only to authenticated requests)
    // Handled by PostAuthRateLimitFilter which runs after JwtAuthFilter.

    // Login/refresh endpoint limits (stricter, per IP)
    private static final int LOGIN_LIMIT_PER_MINUTE = 10;
    private static final int REFRESH_LIMIT_PER_MINUTE = 20;

    // Public machine-registration endpoints are intentionally global buckets:
    // the production stream proxy hides client IPs, so per-IP buckets cannot
    // protect these unauthenticated endpoints today.
    private static final int PUBLIC_REGISTRATION_LOOKUP_LIMIT_PER_MINUTE = 60;
    private static final int PUBLIC_REGISTRATION_SUBMISSION_LIMIT_PER_MINUTE = 30;

    // Bucket TTL: entries not accessed for this duration are evicted
    private static final Duration BUCKET_TTL = Duration.ofMinutes(10);
    private static final long CLEANUP_INTERVAL_MS = 60_000;

    private final ConcurrentMap<String, Bucket> ipBuckets = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Long> ipBucketLastAccess = new ConcurrentHashMap<>();

    private final Bucket publicRegistrationLookupBucket;
    private final Bucket publicRegistrationSubmissionBucket;

    private final TrustedProxyResolver proxyResolver;
    private final int ipLimitPerMinute;
    private volatile long lastCleanup = System.currentTimeMillis();

    @org.springframework.beans.factory.annotation.Autowired
    public RateLimitFilter(TrustedProxyResolver proxyResolver) {
        this(proxyResolver, IP_LIMIT_PER_MINUTE);
    }

    // Visible for tests — lets tests exercise the limiting mechanism with a
    // small bucket instead of the production stopgap ceiling.
    RateLimitFilter(TrustedProxyResolver proxyResolver, int ipLimitPerMinute) {
        this(proxyResolver, ipLimitPerMinute,
                PUBLIC_REGISTRATION_LOOKUP_LIMIT_PER_MINUTE,
                PUBLIC_REGISTRATION_SUBMISSION_LIMIT_PER_MINUTE);
    }

    RateLimitFilter(TrustedProxyResolver proxyResolver,
                    int ipLimitPerMinute,
                    int publicRegistrationLookupLimitPerMinute,
                    int publicRegistrationSubmissionLimitPerMinute) {
        this.proxyResolver = proxyResolver;
        this.ipLimitPerMinute = ipLimitPerMinute;
        this.publicRegistrationLookupBucket = createBucket(publicRegistrationLookupLimitPerMinute);
        this.publicRegistrationSubmissionBucket = createBucket(publicRegistrationSubmissionLimitPerMinute);
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        evictExpiredBuckets();

        String clientIp = proxyResolver.resolveClientIp(request);
        String path = request.getRequestURI();
        boolean recovery = isRecoveryRequest(request);
        if (recovery) {
            response.setHeader("Cache-Control", "no-store");
            if (!recoveryEnabled) {
                recoveryError(response, new PasswordResetException(PasswordResetException.Code.RECOVERY_DISABLED));
                return;
            }
        }

        if (isPublicMachineRegistrationLookup(request.getMethod(), path)) {
            ConsumptionProbe probe = publicRegistrationLookupBucket.tryConsumeAndReturnRemaining(1);
            if (!probe.isConsumed()) {
                log.warn("Public machine-registration lookup rate limit exceeded");
                sendTooManyRequests(response, probe);
                return;
            }
        } else if (isPublicMachineRegistrationSubmission(request.getMethod(), path)) {
            ConsumptionProbe probe = publicRegistrationSubmissionBucket.tryConsumeAndReturnRemaining(1);
            if (!probe.isConsumed()) {
                log.warn("Public machine-registration submission rate limit exceeded");
                sendTooManyRequests(response, probe);
                return;
            }
        }

        // SEC-06: Stricter limits for login/refresh endpoints (brute-force protection)
        if (isLoginEndpoint(path)) {
            Bucket loginBucket = ipBuckets.computeIfAbsent(
                    "login:" + clientIp, k -> createBucket(LOGIN_LIMIT_PER_MINUTE));
            touch(ipBucketLastAccess, "login:" + clientIp);
            ConsumptionProbe probe = loginBucket.tryConsumeAndReturnRemaining(1);
            if (!probe.isConsumed()) {
                log.warn("SEC-06: Login rate limit exceeded for IP={}", clientIp);
                sendTooManyRequests(response, probe);
                return;
            }
        } else if (isRefreshEndpoint(path)) {
            Bucket refreshBucket = ipBuckets.computeIfAbsent(
                    "refresh:" + clientIp, k -> createBucket(REFRESH_LIMIT_PER_MINUTE));
            touch(ipBucketLastAccess, "refresh:" + clientIp);
            ConsumptionProbe probe = refreshBucket.tryConsumeAndReturnRemaining(1);
            if (!probe.isConsumed()) {
                log.warn("SEC-06: Refresh rate limit exceeded for IP={}", clientIp);
                sendTooManyRequests(response, probe);
                return;
            }
        }

        // WebSocket handshakes are exempt from the shared IP bucket: they are
        // already limited per user in PostAuthRateLimitFilter, and until the
        // stream proxy forwards real client IPs this bucket is shared by all
        // users, so reconnect storms would otherwise consume everyone's budget.
        if (isWebSocketHandshake(path)) {
            filterChain.doFilter(request, response);
            return;
        }

        // SEC-06: Pre-auth per-IP limit (applies to all requests)
        Bucket ipBucket = ipBuckets.computeIfAbsent(
                "ip:" + clientIp, k -> createBucket(ipLimitPerMinute));
        touch(ipBucketLastAccess, "ip:" + clientIp);
        ConsumptionProbe ipProbe = ipBucket.tryConsumeAndReturnRemaining(1);
        if (!ipProbe.isConsumed()) {
            log.warn("SEC-06: IP rate limit exceeded for IP={}", clientIp);
            if (recovery) sendRecoveryLimit(response, ipProbe);
            else sendTooManyRequests(response, ipProbe);
            return;
        }

        // SEC-06: Post-auth per-user limit is handled by PostAuthRateLimitFilter,
        // which runs after JwtAuthFilter so the SecurityContext is populated.

        filterChain.doFilter(request, response);
    }

    private boolean isPublicMachineRegistrationLookup(String method, String path) {
        return "GET".equals(method)
                && path != null
                && path.startsWith("/api/v1/public/machine-registrations/");
    }

    private boolean isPublicMachineRegistrationSubmission(String method, String path) {
        return "POST".equals(method)
                && ("/api/v1/public/machine-registrations".equals(path)
                || "/api/v1/public/machine-registrations/".equals(path));
    }

    private boolean isWebSocketHandshake(String path) {
        return path != null && (path.equals("/ws") || path.startsWith("/ws/"));
    }

    private boolean isLoginEndpoint(String path) {
        return "/api/v1/auth/login".equals(path);
    }

    private boolean isRefreshEndpoint(String path) {
        return "/api/v1/auth/refresh".equals(path);
    }

    private Bucket createBucket(int limitPerMinute) {
        Bandwidth limit = Bandwidth.builder().capacity(limitPerMinute)
                .refillIntervally(limitPerMinute, Duration.ofMinutes(1)).build();
        return Bucket.builder().addLimit(limit).build();
    }

    static boolean isRecoveryRequest(HttpServletRequest request) {
        String path = request.getRequestURI();
        return "POST".equals(request.getMethod()) && ("/api/v1/auth/forgot-password/send-otp".equals(path)
                || "/api/v1/auth/forgot-password/resend-otp".equals(path)
                || "/api/v1/auth/forgot-password/verify-otp".equals(path)
                || "/api/v1/auth/forgot-password/reset-password".equals(path));
    }

    static void sendRecoveryLimit(HttpServletResponse response, ConsumptionProbe probe) throws IOException {
        long seconds = (probe.getNanosToWaitForRefill() + 999_999_999L) / 1_000_000_000L;
        recoveryError(response, PasswordResetException.limited(seconds));
    }

    private static void recoveryError(HttpServletResponse response, PasswordResetException ex) throws IOException {
        response.setHeader("Cache-Control", "no-store");
        response.setStatus(ex.status().value());
        response.setContentType("application/json");
        if (ex.retryAfter() > 0) response.setHeader("Retry-After", Long.toString(ex.retryAfter()));
        ERROR_JSON.writeValue(response.getWriter(), ex.body());
    }

    private void sendTooManyRequests(HttpServletResponse response, ConsumptionProbe probe)
            throws IOException {
        long retryAfterSeconds = Math.max(1,
                Duration.ofNanos(probe.getNanosToWaitForRefill()).getSeconds());
        response.setStatus(HttpStatus.TOO_MANY_REQUESTS.value());
        response.setContentType("application/json");
        response.setHeader("Retry-After", String.valueOf(retryAfterSeconds));
        response.getWriter().write(
                "{\"error\":\"Rate limit exceeded. Try again later.\"}");
    }

    /**
     * SEC-06: Evicts bucket entries not accessed within BUCKET_TTL to
     * prevent unbounded memory growth under attack.
     */
    private void evictExpiredBuckets() {
        long now = System.currentTimeMillis();
        if (now - lastCleanup < CLEANUP_INTERVAL_MS) {
            return;
        }
        lastCleanup = now;
        long cutoff = now - BUCKET_TTL.toMillis();

        for (Map.Entry<String, Long> entry : ipBucketLastAccess.entrySet()) {
            if (entry.getValue() < cutoff) {
                String key = entry.getKey();
                ipBuckets.remove(key);
                ipBucketLastAccess.remove(key);
            }
        }
    }

    private void touch(ConcurrentMap<String, Long> lastAccess, String key) {
        lastAccess.put(key, System.currentTimeMillis());
    }
}

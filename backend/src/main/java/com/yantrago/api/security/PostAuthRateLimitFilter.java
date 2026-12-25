package com.yantrago.api.security;

import io.github.bucket4j.Bandwidth;
import io.github.bucket4j.Bucket;
import io.github.bucket4j.ConsumptionProbe;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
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
 * SEC-06: Post-authentication per-user rate limiting.
 *
 * This filter runs AFTER JwtAuthFilter in the security chain, so the
 * SecurityContext is populated and the authenticated user's UUID is
 * available. It enforces a per-user request rate limit that is
 * independent of the client IP.
 *
 * The pre-auth IP limit and login/refresh limits are handled by
 * {@link RateLimitFilter}, which runs before JwtAuthFilter.
 *
 * Bounded expiring state: entries not accessed for 10 minutes are
 * evicted to prevent memory exhaustion.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE + 12)
public class PostAuthRateLimitFilter extends OncePerRequestFilter {

    private static final Logger log = LoggerFactory.getLogger(PostAuthRateLimitFilter.class);

    // API traffic: a screen open costs several parallel calls and users often
    // run the app on two devices sharing one login, so 60/min was hit during
    // normal use. 300/min leaves brute-force protection intact (the sensitive
    // auth endpoints have their own stricter limits in RateLimitFilter).
    private static final int USER_LIMIT_PER_MINUTE = 300;

    // WebSocket handshakes get their own bucket: a healthy app keeps sockets
    // connected, so handshakes are rare. Reconnect storms must never consume
    // the API budget — that is what previously knocked out machine screens.
    private static final int WS_LIMIT_PER_MINUTE = 60;

    private static final Duration BUCKET_TTL = Duration.ofMinutes(10);
    private static final long CLEANUP_INTERVAL_MS = 60_000;

    private final ConcurrentMap<String, Bucket> userBuckets = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Long> userBucketLastAccess = new ConcurrentHashMap<>();
    private final int userLimitPerMinute;
    private volatile long lastCleanup = System.currentTimeMillis();

    public PostAuthRateLimitFilter() {
        this(USER_LIMIT_PER_MINUTE);
    }

    // Visible for tests — exercises the limiting mechanism with a small bucket.
    PostAuthRateLimitFilter(int userLimitPerMinute) {
        this.userLimitPerMinute = userLimitPerMinute;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        evictExpiredBuckets();

        String userId = getUserId(request);
        if (userId != null) {
            boolean wsHandshake = isWebSocketHandshake(request);
            String bucketKey = (wsHandshake ? "ws-user:" : "user:") + userId;
            Bucket userBucket = userBuckets.computeIfAbsent(
                    bucketKey, k -> createBucket(wsHandshake));
            userBucketLastAccess.put(bucketKey, System.currentTimeMillis());

            ConsumptionProbe probe = userBucket.tryConsumeAndReturnRemaining(1);
            if (!probe.isConsumed()) {
                log.warn("SEC-06: User rate limit exceeded for user={}", userId);
                if (RateLimitFilter.isRecoveryRequest(request)) RateLimitFilter.sendRecoveryLimit(response, probe);
                else sendTooManyRequests(response, probe);
                return;
            }
        }

        filterChain.doFilter(request, response);
    }

    private boolean isWebSocketHandshake(HttpServletRequest request) {
        String path = request.getRequestURI();
        return path != null && (path.equals("/ws") || path.startsWith("/ws/"));
    }

    private Bucket createBucket(boolean wsHandshake) {
        int limitPerMinute = wsHandshake ? WS_LIMIT_PER_MINUTE : userLimitPerMinute;
        Bandwidth limit = Bandwidth.builder().capacity(limitPerMinute)
                .refillIntervally(limitPerMinute, Duration.ofMinutes(1)).build();
        return Bucket.builder().addLimit(limit).build();
    }

    private String getUserId(HttpServletRequest request) {
        var auth = org.springframework.security.core.context.SecurityContextHolder
                .getContext().getAuthentication();
        if (auth != null && auth.getPrincipal() instanceof java.util.UUID uuid) {
            return uuid.toString();
        }
        return null;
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

    private void evictExpiredBuckets() {
        long now = System.currentTimeMillis();
        if (now - lastCleanup < CLEANUP_INTERVAL_MS) {
            return;
        }
        lastCleanup = now;
        long cutoff = now - BUCKET_TTL.toMillis();

        for (Map.Entry<String, Long> entry : userBucketLastAccess.entrySet()) {
            if (entry.getValue() < cutoff) {
                String key = entry.getKey();
                userBuckets.remove(key);
                userBucketLastAccess.remove(key);
            }
        }
    }
}

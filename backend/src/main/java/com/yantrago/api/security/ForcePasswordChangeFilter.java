package com.yantrago.api.security;

import io.jsonwebtoken.Claims;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.time.LocalDateTime;
import java.util.UUID;

public class ForcePasswordChangeFilter extends OncePerRequestFilter {

    private static final String AUTH_PATH_PREFIX = "/api/v1/auth";

    private final boolean enabled;

    public ForcePasswordChangeFilter(boolean enabled) {
        this.enabled = enabled;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        if (!shouldBlock(request)) {
            filterChain.doFilter(request, response);
            return;
        }
        writePasswordChangeRequired(response);
    }

    private boolean shouldBlock(HttpServletRequest request) {
        if (!enabled || isAuthPath(request) || !isAuthenticated()) {
            return false;
        }
        Object claimsAttribute = request.getAttribute("jwt.claims");
        if (!(claimsAttribute instanceof Claims claims)) {
            return false;
        }
        return Boolean.TRUE.equals(claims.get("mustChangePassword", Boolean.class));
    }

    private boolean isAuthPath(HttpServletRequest request) {
        String path = request.getRequestURI();
        String contextPath = request.getContextPath();
        if (contextPath != null && !contextPath.isBlank() && path.startsWith(contextPath)) {
            path = path.substring(contextPath.length());
        }
        return path.equals(AUTH_PATH_PREFIX) || path.startsWith(AUTH_PATH_PREFIX + "/");
    }

    private boolean isAuthenticated() {
        Authentication authentication = SecurityContextHolder.getContext().getAuthentication();
        return authentication != null
                && authentication.isAuthenticated()
                && authentication.getPrincipal() instanceof UUID;
    }

    private void writePasswordChangeRequired(HttpServletResponse response) throws IOException {
        response.setStatus(HttpServletResponse.SC_FORBIDDEN);
        response.setContentType("application/json");
        response.getWriter().write("{\"timestamp\":\"" + LocalDateTime.now() + "\""
                + ",\"status\":403"
                + ",\"error\":\"Forbidden\""
                + ",\"code\":\"PASSWORD_CHANGE_REQUIRED\""
                + ",\"message\":\"Password change required\"}");
    }
}

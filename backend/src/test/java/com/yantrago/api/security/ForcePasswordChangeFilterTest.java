package com.yantrago.api.security;

import io.jsonwebtoken.Claims;
import jakarta.servlet.FilterChain;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.util.Collections;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class ForcePasswordChangeFilterTest {

    private HttpServletRequest request;
    private HttpServletResponse response;
    private FilterChain filterChain;
    private StringWriter responseBody;
    private final UUID userId = UUID.randomUUID();

    @BeforeEach
    void setUp() throws Exception {
        request = mock(HttpServletRequest.class);
        response = mock(HttpServletResponse.class);
        filterChain = mock(FilterChain.class);
        responseBody = new StringWriter();
        when(request.getContextPath()).thenReturn("");
        when(response.getWriter()).thenReturn(new PrintWriter(responseBody));
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(userId, null, Collections.emptyList()));
    }

    @AfterEach
    void tearDown() {
        SecurityContextHolder.clearContext();
    }

    @Test
    @DisplayName("Marked token is blocked outside auth paths with PASSWORD_CHANGE_REQUIRED")
    void markedToken_nonAuthPath_blocked() throws Exception {
        markedRequest("/api/v1/machines");

        new ForcePasswordChangeFilter(true).doFilter(request, response, filterChain);

        verify(response).setStatus(403);
        verify(filterChain, never()).doFilter(request, response);
        assertTrue(responseBody.toString().contains("\"code\":\"PASSWORD_CHANGE_REQUIRED\""));
    }

    @Test
    @DisplayName("Marked token can still use auth paths")
    void markedToken_authPath_passes() throws Exception {
        markedRequest("/api/v1/auth/me/password");

        new ForcePasswordChangeFilter(true).doFilter(request, response, filterChain);

        verify(filterChain).doFilter(request, response);
    }

    @Test
    @DisplayName("Unmarked token is not blocked")
    void unmarkedToken_passes() throws Exception {
        requestWithMark("/api/v1/machines", false);

        new ForcePasswordChangeFilter(true).doFilter(request, response, filterChain);

        verify(filterChain).doFilter(request, response);
    }

    @Test
    @DisplayName("Marked token is not blocked when the feature switch is off")
    void markedToken_switchOff_passes() throws Exception {
        markedRequest("/api/v1/machines");

        new ForcePasswordChangeFilter(false).doFilter(request, response, filterChain);

        verify(filterChain).doFilter(request, response);
    }

    @Test
    @DisplayName("Requests without an authenticated user are left to the normal security chain")
    void unauthenticatedRequest_passes() throws Exception {
        SecurityContextHolder.clearContext();
        markedRequest("/api/v1/machines");

        new ForcePasswordChangeFilter(true).doFilter(request, response, filterChain);

        verify(filterChain).doFilter(request, response);
    }

    private void markedRequest(String path) {
        requestWithMark(path, true);
    }

    private void requestWithMark(String path, boolean mustChangePassword) {
        Claims claims = mock(Claims.class);
        when(claims.get("mustChangePassword", Boolean.class)).thenReturn(mustChangePassword);
        when(request.getRequestURI()).thenReturn(path);
        when(request.getAttribute("jwt.claims")).thenReturn(claims);
    }
}

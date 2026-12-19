package com.yantrago.api.controller;

import com.yantrago.api.config.SecurityConfig;
import com.yantrago.api.config.WebMvcConfig;
import com.yantrago.api.security.AuditLogInterceptor;
import com.yantrago.api.security.JwtAuthFilter;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.PostAuthRateLimitFilter;
import com.yantrago.api.security.RateLimitFilter;
import com.yantrago.api.security.TenantContextFilter;
import com.yantrago.api.security.TenantGuard;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.service.JwtService;
import com.yantrago.api.service.OwnerContextService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import java.util.UUID;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = HealthController.class)
@Import({SecurityConfig.class, WebMvcConfig.class, JwtAuthFilter.class, TenantContextFilter.class,
        RateLimitFilter.class, PostAuthRateLimitFilter.class, TrustedProxyResolver.class,
        AuditLogInterceptor.class, JwtService.class, OwnerContextService.class, TenantGuard.class,
        PermissionEvaluator.class})
@AutoConfigureMockMvc
@TestPropertySource(properties = {
        "jwt.access.secret=test-access-secret-at-least-32-characters-long",
        "jwt.refresh.secret=test-refresh-secret-at-least-32-characters-long",
        "security.force-password-change.enabled=true"
})
class ForcedPasswordChangeSecurityTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private JwtService jwtService;

    @Test
    @DisplayName("A marked access token is blocked outside auth paths with PASSWORD_CHANGE_REQUIRED")
    void markedToken_nonAuthPath_returnsPasswordChangeRequired() throws Exception {
        mockMvc.perform(get("/api/v1/health")
                        .header("Authorization", bearerToken(true)))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("PASSWORD_CHANGE_REQUIRED"))
                .andExpect(jsonPath("$.status").value(403));
    }

    @Test
    @DisplayName("An unmarked access token is not blocked")
    void unmarkedToken_nonAuthPath_passes() throws Exception {
        mockMvc.perform(get("/api/v1/health")
                        .header("Authorization", bearerToken(false)))
                .andExpect(status().isOk());
    }

    private String bearerToken(boolean mustChangePassword) {
        return "Bearer " + jwtService.generateAccessToken(UUID.randomUUID(), "customer@example.com",
                UUID.randomUUID(), "CUSTOMER", "", mustChangePassword);
    }
}

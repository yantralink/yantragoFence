package com.yantrago.api.controller;

import com.yantrago.api.config.SecurityConfig;
import com.yantrago.api.config.WebMvcConfig;
import com.yantrago.api.dto.auth.LoginRequest;
import com.yantrago.api.dto.auth.LoginResponse;
import com.yantrago.api.dto.auth.OtpChallengeResponse;
import com.yantrago.api.dto.auth.ResetTokenResponse;
import com.yantrago.api.dto.auth.VerifyOtpRequest;
import com.yantrago.api.exception.PasswordResetException;
import com.yantrago.api.dto.auth.RefreshTokenRequest;
import com.yantrago.api.dto.auth.TokenResponse;
import com.yantrago.api.security.AuditLogInterceptor;
import com.yantrago.api.security.JwtAuthFilter;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.PostAuthRateLimitFilter;
import com.yantrago.api.security.RateLimitFilter;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.security.TenantContextFilter;
import com.yantrago.api.security.TenantGuard;
import com.yantrago.api.service.AuthService;
import com.yantrago.api.service.ForcedPasswordChangeService;
import com.yantrago.api.service.JwtService;
import com.yantrago.api.service.OwnerContextService;
import com.yantrago.api.service.PasswordResetService;
import com.yantrago.api.service.RecoveryCompletionService;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Verifies the auth controller + security filter chain loads and login flow works.
 * Uses @WebMvcTest (sliced test — no DB/Redis/RabbitMQ required).
 * Mocks AuthService so no DB interaction is needed.
 */
@WebMvcTest(controllers = {AuthController.class, HealthController.class, PasswordResetController.class})
@Import({SecurityConfig.class, WebMvcConfig.class, JwtAuthFilter.class, TenantContextFilter.class,
         RateLimitFilter.class, PostAuthRateLimitFilter.class, TrustedProxyResolver.class, AuditLogInterceptor.class, JwtService.class,
         OwnerContextService.class, TenantGuard.class, PermissionEvaluator.class})
@AutoConfigureMockMvc
@TestPropertySource(properties = {
        "auth.password-reset.enabled=true",
        "jwt.access.secret=test-access-secret-at-least-32-characters-long",
        "jwt.refresh.secret=test-refresh-secret-at-least-32-characters-long",
        "jwt.access.ttl=3600",
        "jwt.refresh.ttl=2592000"
})
class AuthControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JwtService jwtService;

    @MockBean
    private AuthService authService;

    @MockBean
    private PasswordResetService recovery;

    @MockBean
    private RecoveryCompletionService completion;

    @Test
    void completionIsPublicWithoutIssuingLoginCredentials() throws Exception {
        UUID id = UUID.randomUUID();
        String token = "A".repeat(43);
        when(completion.verify(eq(new VerifyOtpRequest(id, "004821")), any()))
                .thenReturn(new ResetTokenResponse(token, 300));
        mockMvc.perform(post("/api/v1/auth/forgot-password/verify-otp").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"challengeId\":\"" + id + "\",\"otp\":\"004821\"}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.resetToken").value(token)).andExpect(jsonPath("$.expiresIn").value(300));
        mockMvc.perform(post("/api/v1/auth/forgot-password/reset-password").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"resetToken\":\"" + token + "\",\"newPassword\":\"" + "a".repeat(72) + "\"}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.accessToken").doesNotExist())
                .andExpect(jsonPath("$.message").value("Password updated successfully."));
        verify(completion).reset(any(), any());
    }

    @Test
    void resetRejectsInvalidLengthAndDoesNotEchoPasswords() throws Exception {
        for (String password : new String[]{"short", "        ", "a".repeat(73), "\u00e9".repeat(37)}) {
            mockMvc.perform(post("/api/v1/auth/forgot-password/reset-password").contentType(MediaType.APPLICATION_JSON)
                            .content("{\"resetToken\":\"" + "A".repeat(43) + "\",\"newPassword\":\"" + password + "\"}"))
                    .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"))
                    .andExpect(jsonPath("$.message").value("Invalid recovery request."));
        }
    }

    @Test
    void recoveryDoesNotCoerceNumbersIntoPasswordsOrCodes() throws Exception {
        mockMvc.perform(post("/api/v1/auth/forgot-password/verify-otp").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"challengeId\":\"" + UUID.randomUUID() + "\",\"otp\":123456}"))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
        mockMvc.perform(post("/api/v1/auth/forgot-password/reset-password").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"resetToken\":\"" + "A".repeat(43) + "\",\"newPassword\":12345678}"))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
    }

    @Test
    void malformedOtpIsRejectedBeforeVerification() throws Exception {
        mockMvc.perform(post("/api/v1/auth/forgot-password/verify-otp").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"challengeId\":\"" + UUID.randomUUID() + "\",\"otp\":\"12345\"}"))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
    }

    @Test
    void recoveryIsPublicAndDoesNotCacheOrEchoTheNumber() throws Exception {
        UUID id = UUID.randomUUID();
        when(recovery.send(eq("+919000000000"), any())).thenReturn(new OtpChallengeResponse(id, 300, 60, "generic"));
        mockMvc.perform(post("/api/v1/auth/forgot-password/send-otp").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"mobileNumber\":\"+919000000000\"}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.challengeId").value(id.toString()))
                .andExpect(jsonPath("$.mobileNumber").doesNotExist());
        when(recovery.resend(eq(id), any())).thenThrow(PasswordResetException.limited(48));
        mockMvc.perform(post("/api/v1/auth/forgot-password/resend-otp").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"challengeId\":\"" + id + "\"}"))
                .andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "48"))
                .andExpect(jsonPath("$.code").value("OTP_RATE_LIMITED"));
    }

    @Test
    void malformedRecoveryPayloadsAreRejectedWithoutEchoingInputs() throws Exception {
        for (String path : new String[]{"send-otp", "resend-otp"}) {
            mockMvc.perform(post("/api/v1/auth/forgot-password/" + path).contentType(MediaType.APPLICATION_JSON)
                            .content("{\"mobileNumber\":\"00919000000000\",\"challengeId\":\"bad\"}"))
                    .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"))
                    .andExpect(jsonPath("$.message").value("Invalid recovery request."));
        }
    }

    @MockBean
    private ForcedPasswordChangeService forcedPasswordChangeService;

    @MockBean
    private com.yantrago.api.repository.UserRepository userRepository;

    @MockBean
    private com.yantrago.api.repository.OrganizationRepository organizationRepository;

    @Test
    void login_shouldReturnTokens_whenCredentialsValid() throws Exception {
        LoginRequest request = new LoginRequest();
        request.setEmail("admin@yantrago-demo.com");
        request.setPassword("password");

        LoginResponse.UserInfo userInfo = new LoginResponse.UserInfo(
                UUID.randomUUID().toString(),
                "admin@yantrago-demo.com",
                "Demo Org Admin",
                UUID.randomUUID().toString(),
                "Demo Org"
        );
        LoginResponse response = new LoginResponse("access-token", "refresh-token", "Bearer", 3600, userInfo);

        when(authService.login(any(LoginRequest.class))).thenReturn(response);

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(request)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").value("access-token"))
                .andExpect(jsonPath("$.refreshToken").value("refresh-token"))
                .andExpect(jsonPath("$.tokenType").value("Bearer"))
                .andExpect(jsonPath("$.user.email").value("admin@yantrago-demo.com"));
    }

    @Test
    void login_shouldReturn400_whenEmailMissing() throws Exception {
        String invalidBody = "{\"password\":\"password\"}";

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(invalidBody))
                .andExpect(status().isBadRequest());
    }

    @Test
    void refresh_shouldReturnNewTokens_whenRefreshTokenValid() throws Exception {
        RefreshTokenRequest request = new RefreshTokenRequest();
        request.setRefreshToken("valid-refresh-token");

        TokenResponse response = new TokenResponse("new-access", "new-refresh", "Bearer", 900);
        when(authService.refresh(any(RefreshTokenRequest.class))).thenReturn(response);

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(request)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").value("new-access"));
    }

    @Test
    void logout_shouldReturn204() throws Exception {
        RefreshTokenRequest request = new RefreshTokenRequest();
        request.setRefreshToken("some-refresh-token");

        mockMvc.perform(post("/api/v1/auth/logout")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(request)))
                .andExpect(status().isNoContent());
    }

    @Test
    void setPassword_shouldReturn401_withoutAuth() throws Exception {
        mockMvc.perform(post("/api/v1/auth/me/password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"newPassword\":\"newpass\",\"confirmPassword\":\"newpass\"}"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void setPassword_shouldReturnFreshTokens_whenServiceAccepts() throws Exception {
        UUID userId = UUID.randomUUID();
        UUID orgId = UUID.randomUUID();
        String token = jwtService.generateAccessToken(userId, "customer@example.com", orgId,
                "CUSTOMER", "", true);
        TokenResponse response = new TokenResponse("fresh-access", "fresh-refresh", "Bearer", 900);
        when(forcedPasswordChangeService.changePassword(eq(userId), eq("newpass"), eq("newpass")))
                .thenReturn(response);

        mockMvc.perform(post("/api/v1/auth/me/password")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"newPassword\":\"newpass\",\"confirmPassword\":\"newpass\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.accessToken").value("fresh-access"))
                .andExpect(jsonPath("$.refreshToken").value("fresh-refresh"));

        verify(forcedPasswordChangeService).changePassword(userId, "newpass", "newpass");
    }

    @Test
    void setPassword_shouldReturn400_whenRequiredFieldMissing() throws Exception {
        UUID userId = UUID.randomUUID();
        String token = jwtService.generateAccessToken(userId, "customer@example.com", UUID.randomUUID(),
                "CUSTOMER", "", true);

        mockMvc.perform(post("/api/v1/auth/me/password")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"newPassword\":\"newpass\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void healthEndpoint_shouldBeAccessible_withoutAuth() throws Exception {
        mockMvc.perform(get("/api/v1/health"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("UP"));
    }

    @Test
    void protectedEndpoint_shouldReturn401_withoutAuth() throws Exception {
        // POST to a non-public endpoint without Authorization header
        mockMvc.perform(post("/api/v1/machines")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isUnauthorized());
    }
}

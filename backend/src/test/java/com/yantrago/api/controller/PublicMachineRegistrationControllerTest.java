package com.yantrago.api.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.config.SecurityConfig;
import com.yantrago.api.config.WebMvcConfig;
import com.yantrago.api.dto.machineregistration.CreateMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.MachineRegistrationEligibilityResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationEligibilityStatus;
import com.yantrago.api.dto.machineregistration.MachineRegistrationSubmissionResponse;
import com.yantrago.api.security.AuditLogInterceptor;
import com.yantrago.api.security.JwtAuthFilter;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.PostAuthRateLimitFilter;
import com.yantrago.api.security.RateLimitFilter;
import com.yantrago.api.security.TenantContextFilter;
import com.yantrago.api.security.TenantGuard;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.service.JwtService;
import com.yantrago.api.service.MachineRegistrationService;
import com.yantrago.api.service.OwnerContextService;
import com.yantrago.api.repository.OrganizationRepository;
import com.yantrago.api.repository.UserRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = PublicMachineRegistrationController.class)
@Import({SecurityConfig.class, WebMvcConfig.class, JwtAuthFilter.class, TenantContextFilter.class,
        RateLimitFilter.class, PostAuthRateLimitFilter.class, TrustedProxyResolver.class,
        AuditLogInterceptor.class, JwtService.class, OwnerContextService.class, TenantGuard.class,
        PermissionEvaluator.class})
@AutoConfigureMockMvc
@TestPropertySource(properties = {
        "jwt.access.secret=test-access-secret-at-least-32-characters-long",
        "jwt.refresh.secret=test-refresh-secret-at-least-32-characters-long",
        "jwt.access.ttl=3600",
        "jwt.refresh.ttl=2592000"
})
class PublicMachineRegistrationControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @MockBean
    private MachineRegistrationService machineRegistrationService;

    @MockBean
    private UserRepository userRepository;

    @MockBean
    private OrganizationRepository organizationRepository;

    @Test
    void eligibilityCheck_isPublicAndReturnsMachineStatus() throws Exception {
        when(machineRegistrationService.checkEligibility("YG000123"))
                .thenReturn(new MachineRegistrationEligibilityResponse(
                        "YG000123", MachineRegistrationEligibilityStatus.ELIGIBLE));

        mockMvc.perform(get("/api/v1/public/machine-registrations/YG000123"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.machineId").value("YG000123"))
                .andExpect(jsonPath("$.status").value("ELIGIBLE"));
    }

    @Test
    void submission_isPublicAndReturnsCreatedMessage() throws Exception {
        CreateMachineRegistrationRequest request = new CreateMachineRegistrationRequest(
                "YG000123", "Ramesh Patil", "9876543210");
        when(machineRegistrationService.submit(any(), any(), any()))
                .thenReturn(new MachineRegistrationSubmissionResponse(
                        MachineRegistrationService.SUCCESS_MESSAGE));

        mockMvc.perform(post("/api/v1/public/machine-registrations")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(request)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.message").value(MachineRegistrationService.SUCCESS_MESSAGE));
    }

    @Test
    void submission_validatesRequiredFieldsWithoutCallingService() throws Exception {
        CreateMachineRegistrationRequest request = new CreateMachineRegistrationRequest(
                "YG000123", "", "9876543210");

        mockMvc.perform(post("/api/v1/public/machine-registrations")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(request)))
                .andExpect(status().isBadRequest());

        verify(machineRegistrationService, never()).submit(any(), any(), any());
    }

    @Test
    void nonPublicApiStillRequiresAuthentication() throws Exception {
        mockMvc.perform(get("/api/v1/machines"))
                .andExpect(status().isUnauthorized());
    }
}

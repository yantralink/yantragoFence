package com.yantrago.api.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.config.SecurityConfig;
import com.yantrago.api.config.WebMvcConfig;
import com.yantrago.api.dto.machineregistration.MachineRegistrationPendingCountResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationRequestDto;
import com.yantrago.api.dto.machineregistration.RejectMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.UpdateMachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.model.Organization;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.OrganizationRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.AuditLogInterceptor;
import com.yantrago.api.security.JwtAuthFilter;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.PostAuthRateLimitFilter;
import com.yantrago.api.security.RateLimitFilter;
import com.yantrago.api.security.TenantContextFilter;
import com.yantrago.api.security.TenantGuard;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.service.JwtService;
import com.yantrago.api.service.MachineRegistrationReviewService;
import com.yantrago.api.service.OwnerContextService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.data.domain.PageImpl;
import org.springframework.data.domain.PageRequest;
import org.springframework.http.MediaType;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = MachineRegistrationController.class)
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
class MachineRegistrationControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JwtService jwtService;

    @MockBean
    private MachineRegistrationReviewService reviewService;

    @MockBean
    private UserRepository userRepository;

    @MockBean
    private OrganizationRepository organizationRepository;

    private final UUID orgId = UUID.randomUUID();
    private final UUID requestId = UUID.randomUUID();

    @Test
    void listRequests_requiresAuthentication() throws Exception {
        mockMvc.perform(get("/api/v1/machine-registrations"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void listRequests_returnsPageForOrgAdmin() throws Exception {
        MachineRegistrationRequestDto row = dto();
        when(reviewService.listRequests(eq(MachineRegistrationStatus.PENDING), any()))
                .thenReturn(new PageImpl<>(List.of(row), PageRequest.of(0, 20), 1));

        mockMvc.perform(get("/api/v1/machine-registrations?status=PENDING")
                        .header("Authorization", tokenFor("ORG_ADMIN", orgId)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.content[0].id").value(requestId.toString()))
                .andExpect(jsonPath("$.content[0].machineId").value("YG000123"))
                .andExpect(jsonPath("$.totalElements").value(1));
    }

    @Test
    void pendingCount_returnsCountForOrgAdmin() throws Exception {
        when(reviewService.pendingCount()).thenReturn(new MachineRegistrationPendingCountResponse(3));

        mockMvc.perform(get("/api/v1/machine-registrations/pending-count")
                        .header("Authorization", tokenFor("ORG_ADMIN", orgId)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.count").value(3));
    }

    @Test
    void listRequests_isForbiddenForCustomerRole() throws Exception {
        mockMvc.perform(get("/api/v1/machine-registrations")
                        .header("Authorization", tokenFor("CUSTOMER", orgId)))
                .andExpect(status().isForbidden());
    }

    @Test
    void superAdmin_canListButCannotApprove() throws Exception {
        String superAdminToken = tokenFor("SUPER_ADMIN", null);
        when(reviewService.listRequests(any(), any()))
                .thenReturn(new PageImpl<>(List.of(dto()), PageRequest.of(0, 20), 1));

        mockMvc.perform(get("/api/v1/machine-registrations")
                        .header("Authorization", superAdminToken))
                .andExpect(status().isOk());

        mockMvc.perform(post("/api/v1/machine-registrations/{id}/approve", requestId)
                        .header("Authorization", superAdminToken))
                .andExpect(status().isForbidden());
        verify(reviewService, never()).approveRequest(any());
    }

    @Test
    void superAdmin_cannotEditOrReject() throws Exception {
        String superAdminToken = tokenFor("SUPER_ADMIN", null);
        UpdateMachineRegistrationRequest edit = new UpdateMachineRegistrationRequest(
                "Ramesh Patil", "9876543210");

        mockMvc.perform(put("/api/v1/machine-registrations/{id}", requestId)
                        .header("Authorization", superAdminToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(edit)))
                .andExpect(status().isForbidden());
        mockMvc.perform(post("/api/v1/machine-registrations/{id}/reject", requestId)
                        .header("Authorization", superAdminToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isForbidden());

        verify(reviewService, never()).editRequest(any(), any());
        verify(reviewService, never()).rejectRequest(any(), any());
    }

    @Test
    void approveRequest_returnsUpdatedDtoForOrgAdmin() throws Exception {
        MachineRegistrationRequestDto approved = new MachineRegistrationRequestDto(
                requestId, "YG000123", "Machine", "IMEI", "Ramesh Patil", "9876543210",
                null, MachineRegistrationStatus.APPROVED, UUID.randomUUID(), 1,
                UUID.randomUUID(), "Existing Customer", null,
                LocalDateTime.now(), LocalDateTime.now(), LocalDateTime.now());
        when(reviewService.approveRequest(requestId)).thenReturn(approved);

        mockMvc.perform(post("/api/v1/machine-registrations/{id}/approve", requestId)
                        .header("Authorization", tokenFor("ORG_ADMIN", orgId)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("APPROVED"));
    }

    @Test
    void editRequest_validatesBodyBeforeCallingService() throws Exception {
        UpdateMachineRegistrationRequest invalid = new UpdateMachineRegistrationRequest("", "9876543210");

        mockMvc.perform(put("/api/v1/machine-registrations/{id}", requestId)
                        .header("Authorization", tokenFor("ORG_ADMIN", orgId))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(invalid)))
                .andExpect(status().isBadRequest());

        verify(reviewService, never()).editRequest(any(), any());
    }

    @Test
    void rejectRequest_acceptsOptionalReason() throws Exception {
        when(reviewService.rejectRequest(eq(requestId), any())).thenReturn(dto());

        mockMvc.perform(post("/api/v1/machine-registrations/{id}/reject", requestId)
                        .header("Authorization", tokenFor("ORG_ADMIN", orgId))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(
                                new RejectMachineRegistrationRequest("Wrong machine"))))
                .andExpect(status().isOk());

        verify(reviewService).rejectRequest(eq(requestId), any());
    }

    private MachineRegistrationRequestDto dto() {
        return new MachineRegistrationRequestDto(
                requestId, "YG000123", "Machine", "IMEI", "Ramesh Patil", "9876543210",
                null, MachineRegistrationStatus.PENDING, null, 0, null, null, null,
                LocalDateTime.now(), LocalDateTime.now(), null);
    }

    private String tokenFor(String role, UUID organizationId) {
        UUID userId = UUID.randomUUID();
        User user = new User();
        user.setId(userId);
        user.setEmail(role.toLowerCase() + "@example.com");
        user.setFullName(role);
        user.setOrganizationId(organizationId);
        user.setIsActive(true);
        when(userRepository.findById(userId)).thenReturn(Optional.of(user));
        if (organizationId != null) {
            Organization organization = new Organization();
            organization.setId(organizationId);
            organization.setIsActive(true);
            when(organizationRepository.findById(organizationId)).thenReturn(Optional.of(organization));
        }
        return "Bearer " + jwtService.generateAccessToken(
                userId, user.getEmail(), organizationId, role, "");
    }
}

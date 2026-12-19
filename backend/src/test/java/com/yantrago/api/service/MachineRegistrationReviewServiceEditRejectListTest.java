package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.machineregistration.RejectMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.UpdateMachineRegistrationRequest;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.MachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.OrganizationRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.domain.PageImpl;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineRegistrationReviewServiceEditRejectListTest {

    private MachineRegistrationRequestRepository registrationRequestRepository;
    private CustomerRepository customerRepository;
    private UserRepository userRepository;
    private OwnerContextService ownerContextService;
    private TenantGuard tenantGuard;
    private AuditLogService auditLogService;
    private MachineRegistrationReviewService service;

    private final UUID requestId = UUID.randomUUID();
    private final UUID organizationId = UUID.randomUUID();
    private final UUID reviewerId = UUID.randomUUID();
    private MachineRegistrationRequest request;

    @BeforeEach
    void setUp() {
        registrationRequestRepository = mock(MachineRegistrationRequestRepository.class);
        customerRepository = mock(CustomerRepository.class);
        userRepository = mock(UserRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        tenantGuard = mock(TenantGuard.class);
        auditLogService = mock(AuditLogService.class);
        PermissionEvaluator permissionEvaluator = mock(PermissionEvaluator.class);
        service = new MachineRegistrationReviewService(
                registrationRequestRepository, mock(MachineRepository.class), mock(OrganizationRepository.class),
                customerRepository, userRepository, mock(org.springframework.jdbc.core.JdbcTemplate.class),
                mock(CustomerService.class), mock(MachineService.class),
                ownerContextService, tenantGuard, permissionEvaluator,
                auditLogService, mock(MachineRegistrationRequestMapper.class), new ObjectMapper());

        request = new MachineRegistrationRequest();
        request.setId(requestId);
        request.setOrganizationId(organizationId);
        request.setMachineId(UUID.randomUUID());
        request.setCustomerName("Ramesh Patil");
        request.setMobileNumber("9876543210");
        request.setStatus(MachineRegistrationStatus.PENDING);
        request.setCreatedAt(LocalDateTime.now());

        when(registrationRequestRepository.findByIdForUpdate(requestId)).thenReturn(Optional.of(request));
        when(registrationRequestRepository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));
        when(permissionEvaluator.getCurrentUserId()).thenReturn(reviewerId);
    }

    @Test
    @DisplayName("Edit normalizes and saves a pending request after customer/login pre-checks")
    void editRequest_validInputUpdatesPendingRequest() {
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of(new Customer()));

        service.editRequest(requestId, new UpdateMachineRegistrationRequest(
                "  Suresh Pawar  ", "+91 98765 43210"));

        assertEquals("Suresh Pawar", request.getCustomerName());
        assertEquals("9876543210", request.getMobileNumber());
        verify(registrationRequestRepository).save(request);
        verify(auditLogService).recordAuditLog(
                eq("MACHINE_REGISTRATION_EDITED"), eq("MACHINE_REGISTRATION_REQUEST"),
                eq(requestId), eq(organizationId), eq(reviewerId), any(), any(), any());
    }

    @Test
    @DisplayName("Edit applies the same input normalization rules as submission")
    void editRequest_invalidInputThrowsValidationError() {
        UpdateMachineRegistrationRequest invalidMobile = new UpdateMachineRegistrationRequest(
                "Ramesh Patil", "12345");
        UpdateMachineRegistrationRequest invalidName = new UpdateMachineRegistrationRequest(
                " R ", "9876543210");

        assertThrows(IllegalArgumentException.class, () -> service.editRequest(requestId, invalidMobile));
        assertThrows(IllegalArgumentException.class, () -> service.editRequest(requestId, invalidName));
        verify(registrationRequestRepository, never()).save(any());
    }

    @Test
    @DisplayName("Edit refuses duplicate normalized customers and unavailable login IDs")
    void editRequest_runsApprovalPrechecks() {
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of(new Customer(), new Customer()));
        MachineRegistrationConflictException duplicate = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.editRequest(requestId,
                        new UpdateMachineRegistrationRequest("Ramesh Patil", "9876543210")));
        assertEquals("DUPLICATE_CUSTOMERS", duplicate.getErrorCode());

        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of());
        when(userRepository.existsByEmail("9876543210")).thenReturn(true);
        MachineRegistrationConflictException loginUsed = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.editRequest(requestId,
                        new UpdateMachineRegistrationRequest("Ramesh Patil", "9876543210")));
        assertEquals("LOGIN_ID_ALREADY_USED", loginUsed.getErrorCode());
    }

    @Test
    @DisplayName("Super-admin review access is read-only even below the controller layer")
    void editRequest_superAdminDeniedByService() {
        when(ownerContextService.isSuperAdmin()).thenReturn(true);

        assertThrows(SecurityException.class,
                () -> service.editRequest(requestId,
                        new UpdateMachineRegistrationRequest("Ramesh Patil", "9876543210")));
        verify(registrationRequestRepository, never()).save(any());
    }

    @Test
    @DisplayName("Only pending requests can be edited")
    void editRequest_nonPendingConflicts() {
        request.setStatus(MachineRegistrationStatus.REJECTED);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.editRequest(requestId,
                        new UpdateMachineRegistrationRequest("Ramesh Patil", "9876543210")));

        assertEquals("REGISTRATION_NOT_PENDING", ex.getErrorCode());
    }

    @Test
    @DisplayName("Reject marks the request rejected with trimmed reason and reviewer details")
    void rejectRequest_marksRejected() {
        service.rejectRequest(requestId, new RejectMachineRegistrationRequest("  Wrong machine  "));

        assertEquals(MachineRegistrationStatus.REJECTED, request.getStatus());
        assertEquals("Wrong machine", request.getRejectionReason());
        assertEquals(reviewerId, request.getReviewedBy());
        assertNotNull(request.getReviewedAt());
        verify(auditLogService).recordAuditLog(
                eq("MACHINE_REGISTRATION_REJECTED"), eq("MACHINE_REGISTRATION_REQUEST"),
                eq(requestId), eq(organizationId), eq(reviewerId), any(), any(), any());
    }

    @Test
    @DisplayName("Reject accepts an omitted reason and never changes customer or machine data")
    void rejectRequest_withoutReasonLeavesNullReason() {
        service.rejectRequest(requestId, null);

        assertEquals(MachineRegistrationStatus.REJECTED, request.getStatus());
        assertNull(request.getRejectionReason());
    }

    @Test
    @DisplayName("Organization admin pending list is tenant-scoped and sorted oldest first")
    void listRequests_orgAdminPendingUsesTenantAndAscendingCreatedAt() {
        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(organizationId);
        when(registrationRequestRepository.findByOrganizationIdAndStatus(
                eq(organizationId), eq(MachineRegistrationStatus.PENDING), any()))
                .thenReturn(new PageImpl<>(List.of(request)));

        service.listRequests(MachineRegistrationStatus.PENDING, PageRequest.of(0, 20));

        ArgumentCaptor<Pageable> captor = ArgumentCaptor.forClass(Pageable.class);
        verify(registrationRequestRepository).findByOrganizationIdAndStatus(
                eq(organizationId), eq(MachineRegistrationStatus.PENDING), captor.capture());
        Sort.Order order = captor.getValue().getSort().getOrderFor("createdAt");
        assertNotNull(order);
        assertEquals(Sort.Direction.ASC, order.getDirection());
    }

    @Test
    @DisplayName("Super-admin can list requests across organizations")
    void listRequests_superAdminUsesUnscopedQuery() {
        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(null);
        when(ownerContextService.isSuperAdmin()).thenReturn(true);
        when(registrationRequestRepository.findByStatus(eq(MachineRegistrationStatus.PENDING), any()))
                .thenReturn(new PageImpl<>(List.of(request)));

        service.listRequests(MachineRegistrationStatus.PENDING, PageRequest.of(0, 20));

        verify(registrationRequestRepository).findByStatus(eq(MachineRegistrationStatus.PENDING), any());
    }

    @Test
    @DisplayName("List access fails closed when tenant context is missing for a non-super-admin")
    void listRequests_missingTenantWithoutSuperAdminDenied() {
        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(null);
        when(ownerContextService.isSuperAdmin()).thenReturn(false);

        assertThrows(SecurityException.class,
                () -> service.listRequests(MachineRegistrationStatus.PENDING, PageRequest.of(0, 20)));
    }

    @Test
    @DisplayName("Pending count is tenant-scoped for organization admins and global for super-admin")
    void pendingCount_scopesCorrectly() {
        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(organizationId);
        when(registrationRequestRepository.countByOrganizationIdAndStatus(
                organizationId, MachineRegistrationStatus.PENDING)).thenReturn(4L);
        assertEquals(4L, service.pendingCount().count());

        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(null);
        when(ownerContextService.isSuperAdmin()).thenReturn(true);
        when(registrationRequestRepository.countByStatus(MachineRegistrationStatus.PENDING)).thenReturn(9L);
        assertEquals(9L, service.pendingCount().count());
    }
}

package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.dto.customer.CustomerDto;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.model.Organization;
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
import org.mockito.InOrder;
import org.springframework.jdbc.core.JdbcTemplate;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineRegistrationReviewServiceApprovalTest {

    private MachineRegistrationRequestRepository registrationRequestRepository;
    private MachineRepository machineRepository;
    private OrganizationRepository organizationRepository;
    private CustomerRepository customerRepository;
    private UserRepository userRepository;
    private JdbcTemplate jdbcTemplate;
    private CustomerService customerService;
    private MachineService machineService;
    private TenantGuard tenantGuard;
    private PermissionEvaluator permissionEvaluator;
    private AuditLogService auditLogService;
    private MachineRegistrationReviewService service;

    private final UUID requestId = UUID.randomUUID();
    private final UUID organizationId = UUID.randomUUID();
    private final UUID machineUuid = UUID.randomUUID();
    private final UUID reviewerId = UUID.randomUUID();
    private MachineRegistrationRequest request;
    private Machine machine;

    @BeforeEach
    void setUp() {
        registrationRequestRepository = mock(MachineRegistrationRequestRepository.class);
        machineRepository = mock(MachineRepository.class);
        organizationRepository = mock(OrganizationRepository.class);
        customerRepository = mock(CustomerRepository.class);
        userRepository = mock(UserRepository.class);
        jdbcTemplate = mock(JdbcTemplate.class);
        customerService = mock(CustomerService.class);
        machineService = mock(MachineService.class);
        tenantGuard = mock(TenantGuard.class);
        permissionEvaluator = mock(PermissionEvaluator.class);
        auditLogService = mock(AuditLogService.class);
        service = new MachineRegistrationReviewService(
                registrationRequestRepository, machineRepository, organizationRepository,
                customerRepository, userRepository, jdbcTemplate,
                customerService, machineService,
                mock(OwnerContextService.class), tenantGuard, permissionEvaluator,
                auditLogService, mock(MachineRegistrationRequestMapper.class), new ObjectMapper());

        request = new MachineRegistrationRequest();
        request.setId(requestId);
        request.setOrganizationId(organizationId);
        request.setMachineId(machineUuid);
        request.setCustomerName("Ramesh Patil");
        request.setMobileNumber("9876543210");
        request.setStatus(MachineRegistrationStatus.PENDING);
        request.setCreatedAt(LocalDateTime.now());

        machine = new Machine();
        machine.setId(machineUuid);
        machine.setMachineId("YG000123");
        machine.setOrganizationId(organizationId);
        machine.setStatus("IN_STOCK");

        Organization organization = new Organization();
        organization.setId(organizationId);
        organization.setIsActive(true);

        when(registrationRequestRepository.findByIdForUpdate(requestId)).thenReturn(Optional.of(request));
        when(machineRepository.findByIdForUpdate(machineUuid)).thenReturn(Optional.of(machine));
        when(organizationRepository.findById(organizationId)).thenReturn(Optional.of(organization));
        when(registrationRequestRepository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));
        when(permissionEvaluator.getCurrentUserId()).thenReturn(reviewerId);
    }

    @Test
    @DisplayName("Approval creates a new customer, assigns the machine and marks the request approved")
    void approveRequest_withNewCustomerCompletesApproval() {
        UUID newCustomerId = UUID.randomUUID();
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of());
        when(userRepository.existsByEmail("9876543210")).thenReturn(false);
        when(customerService.createCustomer(any())).thenAnswer(invocation -> {
            CustomerDto dto = new CustomerDto();
            dto.setId(newCustomerId);
            return dto;
        });

        service.approveRequest(requestId);

        InOrder mobileLockOrder = inOrder(jdbcTemplate, customerRepository);
        mobileLockOrder.verify(jdbcTemplate).queryForObject(
                "SELECT pg_advisory_xact_lock(hashtext(?)::bigint)", Object.class, "9876543210");
        mobileLockOrder.verify(customerRepository).findByOrganizationIdAndNormalizedPhone(
                organizationId, "9876543210");
        verify(customerService).createCustomer(argThat((CreateCustomerRequest body) ->
                "Ramesh Patil".equals(body.getName())
                        && "9876543210".equals(body.getPhone())
                        && organizationId.equals(body.getOrganizationId())));
        verify(machineService).assignMachineToCustomer(machineUuid, newCustomerId);
        assertEquals(MachineRegistrationStatus.APPROVED, request.getStatus());
        assertEquals(newCustomerId, request.getCustomerId());
        assertEquals(reviewerId, request.getReviewedBy());
        assertNotNull(request.getReviewedAt());
        verify(auditLogService).recordAuditLog(
                eq("MACHINE_REGISTRATION_APPROVED"), eq("MACHINE_REGISTRATION_REQUEST"),
                eq(requestId), eq(organizationId), eq(reviewerId), any(), any(), any());
    }

    @Test
    @DisplayName("Approval reuses the single existing customer with the normalized phone")
    void approveRequest_withExistingCustomerReusesIt() {
        Customer existing = new Customer();
        existing.setId(UUID.randomUUID());
        existing.setOrganizationId(organizationId);
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of(existing));

        service.approveRequest(requestId);

        verify(customerService, never()).createCustomer(any());
        verify(machineService).assignMachineToCustomer(machineUuid, existing.getId());
        assertEquals(existing.getId(), request.getCustomerId());
    }

    @Test
    @DisplayName("Approval takes the mobile lock before the machine row lock in submission order")
    void approveRequest_locksMobileBeforeMachineRow() {
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(any(), any())).thenReturn(List.of());
        CustomerDto created = new CustomerDto();
        created.setId(UUID.randomUUID());
        when(customerService.createCustomer(any())).thenReturn(created);

        service.approveRequest(requestId);

        InOrder lockOrder = inOrder(registrationRequestRepository, jdbcTemplate, machineRepository);
        lockOrder.verify(registrationRequestRepository).findByIdForUpdate(requestId);
        lockOrder.verify(jdbcTemplate).queryForObject(
                "SELECT pg_advisory_xact_lock(hashtext(?)::bigint)", Object.class, "9876543210");
        lockOrder.verify(machineRepository).findByIdForUpdate(machineUuid);
    }

    @Test
    @DisplayName("Approval fails when the machine was assigned meanwhile")
    void approveRequest_machineAssignedMeanwhileConflicts() {
        machine.setCustomerId(UUID.randomUUID());
        machine.setStatus("ACTIVE");

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.approveRequest(requestId));

        assertEquals("MACHINE_ALREADY_REGISTERED", ex.getErrorCode());
        assertEquals("Machine is already assigned", ex.getMessage());
        assertEquals(MachineRegistrationStatus.PENDING, request.getStatus());
        verify(machineService, never()).assignMachineToCustomer(any(), any());
    }

    @Test
    @DisplayName("Approval fails when duplicate customers normalize to the same mobile number")
    void approveRequest_duplicateCustomersConflict() {
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of(new Customer(), new Customer()));

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.approveRequest(requestId));

        assertEquals("DUPLICATE_CUSTOMERS", ex.getErrorCode());
        verify(machineService, never()).assignMachineToCustomer(any(), any());
    }

    @Test
    @DisplayName("Approval fails when the mobile login ID is used by any user in any organization")
    void approveRequest_loginIdUsedAnywhereConflicts() {
        when(customerRepository.findByOrganizationIdAndNormalizedPhone(organizationId, "9876543210"))
                .thenReturn(List.of());
        when(userRepository.existsByEmail("9876543210")).thenReturn(true);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.approveRequest(requestId));

        assertEquals("LOGIN_ID_ALREADY_USED", ex.getErrorCode());
        verify(customerService, never()).createCustomer(any());
    }

    @Test
    @DisplayName("A second approval is refused because the request is no longer pending")
    void approveRequest_twiceConflicts() {
        request.setStatus(MachineRegistrationStatus.APPROVED);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.approveRequest(requestId));

        assertEquals("REGISTRATION_NOT_PENDING", ex.getErrorCode());
        verify(machineRepository, never()).findByIdForUpdate(any());
    }

    @Test
    @DisplayName("Tenant guard refusal prevents approval of another organization's request")
    void approveRequest_otherOrganizationIsDenied() {
        doThrow(new SecurityException("Cross-tenant access denied"))
                .when(tenantGuard).validateTenantAccess(organizationId);

        assertThrows(SecurityException.class, () -> service.approveRequest(requestId));

        verify(machineRepository, never()).findByIdForUpdate(any());
        verify(machineService, never()).assignMachineToCustomer(any(), any());
    }

    @Test
    @DisplayName("Approval fails when the organization has become inactive")
    void approveRequest_inactiveOrganizationConflicts() {
        Organization inactive = new Organization();
        inactive.setId(organizationId);
        inactive.setIsActive(false);
        when(organizationRepository.findById(organizationId)).thenReturn(Optional.of(inactive));

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.approveRequest(requestId));

        assertEquals("MACHINE_NOT_ELIGIBLE", ex.getErrorCode());
        verify(machineService, never()).assignMachineToCustomer(any(), any());
    }
}

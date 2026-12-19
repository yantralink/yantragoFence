package com.yantrago.api.service;

import com.yantrago.api.dto.machineregistration.CreateMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.MachineRegistrationEligibilityResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationEligibilityStatus;
import com.yantrago.api.dto.machineregistration.MachineRegistrationSubmissionResponse;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.exception.MachineRegistrationNotFoundException;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.model.Organization;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.OrganizationRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineRegistrationServiceTest {

    private MachineRepository machineRepository;
    private OrganizationRepository organizationRepository;
    private MachineRegistrationRequestRepository registrationRequestRepository;
    private JdbcTemplate jdbcTemplate;
    private AuditLogService auditLogService;
    private MachineRegistrationService service;

    private final UUID organizationId = UUID.randomUUID();
    private final UUID machineUuid = UUID.randomUUID();
    private Machine machine;

    @BeforeEach
    void setUp() {
        machineRepository = mock(MachineRepository.class);
        organizationRepository = mock(OrganizationRepository.class);
        registrationRequestRepository = mock(MachineRegistrationRequestRepository.class);
        jdbcTemplate = mock(JdbcTemplate.class);
        auditLogService = mock(AuditLogService.class);
        service = new MachineRegistrationService(machineRepository, organizationRepository,
                registrationRequestRepository, jdbcTemplate, auditLogService);

        machine = new Machine();
        machine.setId(machineUuid);
        machine.setMachineId("YG000123");
        machine.setOrganizationId(organizationId);
        machine.setStatus("IN_STOCK");
    }

    @Test
    @DisplayName("Eligibility returns ELIGIBLE for an unassigned in-stock machine in an active organization")
    void checkEligibility_returnsEligible() {
        arrangeEligibleMachine();

        MachineRegistrationEligibilityResponse response = service.checkEligibility(" yg000123 ");

        assertEquals("YG000123", response.machineId());
        assertEquals(MachineRegistrationEligibilityStatus.ELIGIBLE, response.status());
    }

    @Test
    @DisplayName("Eligibility returns ALREADY_REGISTERED when the machine has a customer or is not IN_STOCK")
    void checkEligibility_alreadyRegisteredWhenAssignedOrNotInStock() {
        machine.setCustomerId(UUID.randomUUID());
        arrangeEligibleMachine();
        assertEquals(MachineRegistrationEligibilityStatus.ALREADY_REGISTERED,
                service.checkEligibility("YG000123").status());

        machine.setCustomerId(null);
        machine.setStatus("ACTIVE");
        assertEquals(MachineRegistrationEligibilityStatus.ALREADY_REGISTERED,
                service.checkEligibility("YG000123").status());
    }

    @Test
    @DisplayName("Eligibility returns PENDING when a pending request exists")
    void checkEligibility_pendingWhenRequestExists() {
        arrangeEligibleMachine();
        when(registrationRequestRepository.existsByMachineIdAndStatus(
                machineUuid, MachineRegistrationStatus.PENDING)).thenReturn(true);

        MachineRegistrationEligibilityResponse response = service.checkEligibility("YG000123");

        assertEquals(MachineRegistrationEligibilityStatus.PENDING, response.status());
    }

    @Test
    @DisplayName("Unknown or malformed machine IDs return the generic public 404 error")
    void checkEligibility_unknownMachineUsesGenericMessage() {
        when(machineRepository.findByMachineId("YG000123")).thenReturn(Optional.empty());

        MachineRegistrationNotFoundException unknown = assertThrows(
                MachineRegistrationNotFoundException.class,
                () -> service.checkEligibility("YG000123"));
        MachineRegistrationNotFoundException malformed = assertThrows(
                MachineRegistrationNotFoundException.class,
                () -> service.checkEligibility("not-a-machine"));

        assertEquals(MachineRegistrationService.GENERIC_MACHINE_MESSAGE, unknown.getMessage());
        assertEquals(MachineRegistrationService.GENERIC_MACHINE_MESSAGE, malformed.getMessage());
    }

    @Test
    @DisplayName("Machines without an organization or with an inactive organization use the generic public 404 error")
    void checkEligibility_ineligibleOrganizationUsesGenericMessage() {
        machine.setOrganizationId(null);
        when(machineRepository.findByMachineId("YG000123")).thenReturn(Optional.of(machine));

        MachineRegistrationNotFoundException noOrganization = assertThrows(
                MachineRegistrationNotFoundException.class,
                () -> service.checkEligibility("YG000123"));
        assertEquals(MachineRegistrationService.GENERIC_MACHINE_MESSAGE, noOrganization.getMessage());

        machine.setOrganizationId(organizationId);
        Organization inactive = new Organization();
        inactive.setId(organizationId);
        inactive.setIsActive(false);
        when(organizationRepository.findById(organizationId)).thenReturn(Optional.of(inactive));

        MachineRegistrationNotFoundException inactiveOrganization = assertThrows(
                MachineRegistrationNotFoundException.class,
                () -> service.checkEligibility("YG000123"));
        assertEquals(MachineRegistrationService.GENERIC_MACHINE_MESSAGE, inactiveOrganization.getMessage());
    }

    @Test
    @DisplayName("Submission normalizes machine ID, customer name and mobile number before inserting")
    void submit_normalizesAndInsertsPendingRequest() {
        arrangeSuccessfulSubmission();
        CreateMachineRegistrationRequest request = new CreateMachineRegistrationRequest(
                " yg000123 ", "  Ramesh Patil  ", "+91 98765 43210");

        MachineRegistrationSubmissionResponse response = service.submit(request, "203.0.113.7", "JUnit");

        assertEquals(MachineRegistrationService.SUCCESS_MESSAGE, response.message());
        verify(registrationRequestRepository).insertPendingIfAbsent(
                any(UUID.class),
                eq(organizationId),
                eq(machineUuid),
                eq("Ramesh Patil"),
                eq("9876543210"),
                eq(MachineRegistrationStatus.PENDING.name()),
                any(LocalDateTime.class),
                any(LocalDateTime.class));
    }

    @Test
    @DisplayName("Successful submission writes an audit entry without exposing the full mobile number")
    void submit_writesMaskedAuditEntry() {
        arrangeSuccessfulSubmission();
        CreateMachineRegistrationRequest request = new CreateMachineRegistrationRequest(
                "YG000123", "Ramesh Patil", "9876543210");

        service.submit(request, "203.0.113.7", "JUnit");

        verify(auditLogService).recordAuditLog(
                eq("MACHINE_REGISTRATION_SUBMITTED"),
                eq("MACHINE_REGISTRATION_REQUEST"),
                any(UUID.class),
                eq(organizationId),
                isNull(),
                eq("203.0.113.7"),
                eq("JUnit"),
                argThat(details -> details.contains("machineId")
                        && details.contains("******3210")
                        && !details.contains("9876543210")));
    }

    @Test
    @DisplayName("Submission keeps only the last ten digits after removing non-digits")
    void submit_keepsLastTenDigits() {
        arrangeSuccessfulSubmission();
        CreateMachineRegistrationRequest request = new CreateMachineRegistrationRequest(
                "YG000123", "Ramesh Patil", "+91 (0) 98765-43210");

        service.submit(request, null, null);

        verify(registrationRequestRepository).insertPendingIfAbsent(
                any(UUID.class), eq(organizationId), eq(machineUuid), eq("Ramesh Patil"),
                eq("9876543210"), anyString(), any(LocalDateTime.class), any(LocalDateTime.class));
    }

    @Test
    @DisplayName("Submission rejects malformed machine IDs, invalid mobile numbers and short names")
    void submit_invalidInputThrowsValidationErrors() {
        CreateMachineRegistrationRequest badMachine = new CreateMachineRegistrationRequest(
                "YG-000123", "Ramesh Patil", "9876543210");
        CreateMachineRegistrationRequest tooShort = new CreateMachineRegistrationRequest(
                "YG000123", "Ramesh Patil", "98765");
        CreateMachineRegistrationRequest invalidSeries = new CreateMachineRegistrationRequest(
                "YG000123", "Ramesh Patil", "5876543210");
        CreateMachineRegistrationRequest shortName = new CreateMachineRegistrationRequest(
                "YG000123", " R ", "9876543210");

        assertThrows(IllegalArgumentException.class, () -> service.submit(badMachine, null, null));
        assertThrows(IllegalArgumentException.class, () -> service.submit(tooShort, null, null));
        assertThrows(IllegalArgumentException.class, () -> service.submit(invalidSeries, null, null));
        assertThrows(IllegalArgumentException.class, () -> service.submit(shortName, null, null));
    }

    @Test
    @DisplayName("Submission conflicts when the machine is already registered")
    void submit_alreadyRegisteredMachineConflicts() {
        machine.setCustomerId(UUID.randomUUID());
        arrangeEligibleMachine();

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.submit(validRequest(), null, null));

        assertEquals("MACHINE_ALREADY_REGISTERED", ex.getErrorCode());
        assertEquals(MachineRegistrationService.ALREADY_REGISTERED_MESSAGE, ex.getMessage());
        verify(registrationRequestRepository, never()).insertPendingIfAbsent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Submission conflicts when a pending request already exists")
    void submit_existingPendingRequestConflicts() {
        arrangeEligibleMachine();
        when(registrationRequestRepository.existsByMachineIdAndStatus(
                machineUuid, MachineRegistrationStatus.PENDING)).thenReturn(true);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.submit(validRequest(), null, null));

        assertEquals("MACHINE_REGISTRATION_PENDING", ex.getErrorCode());
        assertEquals(MachineRegistrationService.PENDING_MESSAGE, ex.getMessage());
    }

    @Test
    @DisplayName("Submission conflicts when the mobile number already has five pending requests")
    void submit_mobileCapConflicts() {
        arrangeEligibleMachine();
        when(registrationRequestRepository.countByMobileNumberAndStatus(
                "9876543210", MachineRegistrationStatus.PENDING))
                .thenReturn((long) MachineRegistrationService.MAX_PENDING_REQUESTS_PER_MOBILE);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.submit(validRequest(), null, null));

        assertEquals("MOBILE_REGISTRATION_LIMIT_REACHED", ex.getErrorCode());
        verify(registrationRequestRepository, never()).insertPendingIfAbsent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("A concurrent duplicate pending insert is converted to a conflict")
    void submit_concurrentPendingInsertConflicts() {
        arrangeEligibleMachine();
        when(registrationRequestRepository.insertPendingIfAbsent(
                any(), any(), any(), any(), any(), any(), any(), any())).thenReturn(0);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> service.submit(validRequest(), null, null));

        assertEquals("MACHINE_REGISTRATION_PENDING", ex.getErrorCode());
    }

    private void arrangeEligibleMachine() {
        when(machineRepository.findByMachineId("YG000123")).thenReturn(Optional.of(machine));
        Organization organization = new Organization();
        organization.setId(organizationId);
        organization.setIsActive(true);
        when(organizationRepository.findById(organizationId)).thenReturn(Optional.of(organization));
    }

    private void arrangeSuccessfulSubmission() {
        arrangeEligibleMachine();
        when(registrationRequestRepository.insertPendingIfAbsent(
                any(), any(), any(), any(), any(), any(), any(), any())).thenReturn(1);
    }

    private CreateMachineRegistrationRequest validRequest() {
        return new CreateMachineRegistrationRequest("YG000123", "Ramesh Patil", "9876543210");
    }
}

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
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Locale;
import java.util.UUID;
import java.util.regex.Pattern;

/**
 * Public machine-registration intake. This service only validates and stores
 * PENDING requests; it never creates customers or assigns machines.
 */
@Service
public class MachineRegistrationService {

    private static final Logger log = LoggerFactory.getLogger(MachineRegistrationService.class);

    static final Pattern MACHINE_ID_PATTERN = Pattern.compile("^YG\\d{6}$");
    static final Pattern MOBILE_NUMBER_PATTERN = Pattern.compile("^[6-9]\\d{9}$");
    static final int MAX_PENDING_REQUESTS_PER_MOBILE = 5;

    public static final String GENERIC_MACHINE_MESSAGE =
            "This machine cannot be registered. Please contact your seller.";
    public static final String ALREADY_REGISTERED_MESSAGE = "This machine is already registered.";
    public static final String PENDING_MESSAGE =
            "A registration request for this machine is already waiting for approval.";
    public static final String SUCCESS_MESSAGE =
            "Registration submitted successfully. Your machine will be activated after admin approval.";

    private final MachineRepository machineRepository;
    private final OrganizationRepository organizationRepository;
    private final MachineRegistrationRequestRepository registrationRequestRepository;
    private final JdbcTemplate jdbcTemplate;
    private final AuditLogService auditLogService;

    public MachineRegistrationService(MachineRepository machineRepository,
                                      OrganizationRepository organizationRepository,
                                      MachineRegistrationRequestRepository registrationRequestRepository,
                                      JdbcTemplate jdbcTemplate,
                                      AuditLogService auditLogService) {
        this.machineRepository = machineRepository;
        this.organizationRepository = organizationRepository;
        this.registrationRequestRepository = registrationRequestRepository;
        this.jdbcTemplate = jdbcTemplate;
        this.auditLogService = auditLogService;
    }

    @Transactional(readOnly = true)
    public MachineRegistrationEligibilityResponse checkEligibility(String machineIdInput) {
        String machineId;
        try {
            machineId = normalizeMachineId(machineIdInput);
        } catch (IllegalArgumentException ex) {
            throw new MachineRegistrationNotFoundException(GENERIC_MACHINE_MESSAGE);
        }

        Machine machine = findPubliclyRegisterableMachine(machineId);
        MachineRegistrationEligibilityStatus status = eligibilityForMachine(machine);
        return new MachineRegistrationEligibilityResponse(machineId, status);
    }

    @Transactional
    public MachineRegistrationSubmissionResponse submit(CreateMachineRegistrationRequest request,
                                                        String ipAddress,
                                                        String userAgent) {
        NormalizedInput input = normalizeInput(request);
        Machine machine = findPubliclyRegisterableMachine(input.machineId());

        lockMobileNumber(jdbcTemplate, input.mobileNumber());
        enforceMobilePendingCap(input.mobileNumber());
        ensureMachineAcceptsRequest(machine);

        UUID requestId = insertPendingRequest(machine, input);
        auditSubmission(requestId, machine, input, ipAddress, userAgent);

        log.info("Machine registration request {} submitted for machine {}", requestId, input.machineId());
        return new MachineRegistrationSubmissionResponse(SUCCESS_MESSAGE);
    }

    private NormalizedInput normalizeInput(CreateMachineRegistrationRequest request) {
        return new NormalizedInput(
                normalizeMachineId(request.machineId()),
                normalizeCustomerName(request.customerName()),
                normalizeMobileNumber(request.mobileNumber()));
    }

    static void lockMobileNumber(JdbcTemplate jdbcTemplate, String mobileNumber) {
        // Serialize phone-number-sensitive work inside this database transaction
        // so concurrent submissions/approvals cannot bypass the mobile checks.
        jdbcTemplate.queryForObject("SELECT pg_advisory_xact_lock(hashtext(?)::bigint)", Object.class, mobileNumber);
    }

    private void enforceMobilePendingCap(String mobileNumber) {
        long pendingForMobile = registrationRequestRepository.countByMobileNumberAndStatus(
                mobileNumber, MachineRegistrationStatus.PENDING);
        if (pendingForMobile >= MAX_PENDING_REQUESTS_PER_MOBILE) {
            throw new MachineRegistrationConflictException(
                    "MOBILE_REGISTRATION_LIMIT_REACHED",
                    "Too many registration requests are waiting for approval for this mobile number.");
        }
    }

    private void ensureMachineAcceptsRequest(Machine machine) {
        MachineRegistrationEligibilityStatus eligibility = eligibilityForMachine(machine);
        if (eligibility == MachineRegistrationEligibilityStatus.ALREADY_REGISTERED) {
            throw new MachineRegistrationConflictException("MACHINE_ALREADY_REGISTERED", ALREADY_REGISTERED_MESSAGE);
        }
        if (eligibility == MachineRegistrationEligibilityStatus.PENDING) {
            throw new MachineRegistrationConflictException("MACHINE_REGISTRATION_PENDING", PENDING_MESSAGE);
        }
    }

    private UUID insertPendingRequest(Machine machine, NormalizedInput input) {
        UUID requestId = UUID.randomUUID();
        LocalDateTime now = LocalDateTime.now();
        int inserted = registrationRequestRepository.insertPendingIfAbsent(
                requestId,
                machine.getOrganizationId(),
                machine.getId(),
                input.customerName(),
                input.mobileNumber(),
                MachineRegistrationStatus.PENDING.name(),
                now,
                now);
        if (inserted == 0) {
            throw new MachineRegistrationConflictException("MACHINE_REGISTRATION_PENDING", PENDING_MESSAGE);
        }
        return requestId;
    }

    private void auditSubmission(UUID requestId,
                                 Machine machine,
                                 NormalizedInput input,
                                 String ipAddress,
                                 String userAgent) {
        auditLogService.recordAuditLog(
                "MACHINE_REGISTRATION_SUBMITTED",
                "MACHINE_REGISTRATION_REQUEST",
                requestId,
                machine.getOrganizationId(),
                null,
                ipAddress,
                userAgent,
                "{\"machineId\":\"" + input.machineId() + "\",\"mobileNumber\":\""
                        + maskMobileNumber(input.mobileNumber()) + "\"}");
    }

    private record NormalizedInput(String machineId, String customerName, String mobileNumber) {
    }

    private Machine findPubliclyRegisterableMachine(String machineId) {
        Machine machine = machineRepository.findByMachineId(machineId)
                .orElseThrow(() -> new MachineRegistrationNotFoundException(GENERIC_MACHINE_MESSAGE));
        if (machine.getOrganizationId() == null) {
            throw new MachineRegistrationNotFoundException(GENERIC_MACHINE_MESSAGE);
        }
        Organization organization = organizationRepository.findById(machine.getOrganizationId())
                .orElseThrow(() -> new MachineRegistrationNotFoundException(GENERIC_MACHINE_MESSAGE));
        if (!Boolean.TRUE.equals(organization.getIsActive())) {
            throw new MachineRegistrationNotFoundException(GENERIC_MACHINE_MESSAGE);
        }
        return machine;
    }

    private MachineRegistrationEligibilityStatus eligibilityForMachine(Machine machine) {
        if (machine.getCustomerId() != null || !"IN_STOCK".equals(machine.getStatus())) {
            return MachineRegistrationEligibilityStatus.ALREADY_REGISTERED;
        }
        if (registrationRequestRepository.existsByMachineIdAndStatus(
                machine.getId(), MachineRegistrationStatus.PENDING)) {
            return MachineRegistrationEligibilityStatus.PENDING;
        }
        return MachineRegistrationEligibilityStatus.ELIGIBLE;
    }

    static String normalizeMachineId(String input) {
        if (input == null || input.isBlank()) {
            throw new IllegalArgumentException("Machine ID is required");
        }
        String normalized = input.trim().toUpperCase(Locale.ROOT);
        if (!MACHINE_ID_PATTERN.matcher(normalized).matches()) {
            throw new IllegalArgumentException("Machine ID must be in the format YG000000");
        }
        return normalized;
    }

    static String normalizeCustomerName(String input) {
        if (input == null || input.isBlank()) {
            throw new IllegalArgumentException("Customer name is required");
        }
        String normalized = input.trim();
        if (normalized.length() < 2 || normalized.length() > 255) {
            throw new IllegalArgumentException("Customer name must be between 2 and 255 characters");
        }
        return normalized;
    }

    static String normalizeMobileNumber(String input) {
        if (input == null || input.isBlank()) {
            throw new IllegalArgumentException("Mobile number is required");
        }
        String digits = input.replaceAll("\\D", "");
        String normalized = digits.length() > 10 ? digits.substring(digits.length() - 10) : digits;
        if (!MOBILE_NUMBER_PATTERN.matcher(normalized).matches()) {
            throw new IllegalArgumentException("Mobile number must be a valid 10-digit Indian mobile number");
        }
        return normalized;
    }

    private String maskMobileNumber(String mobileNumber) {
        return "******" + mobileNumber.substring(6);
    }
}

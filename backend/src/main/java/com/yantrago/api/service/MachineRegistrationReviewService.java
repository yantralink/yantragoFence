package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.dto.machineregistration.MachineRegistrationPendingCountResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationRequestDto;
import com.yantrago.api.dto.machineregistration.RejectMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.UpdateMachineRegistrationRequest;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.exception.MachineRegistrationNotFoundException;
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
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageImpl;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Pageable;
import org.springframework.data.domain.Sort;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Organization-admin review workflow for public machine registration requests.
 * Approval intentionally reuses CustomerService and MachineService instead of
 * writing customer or assignment rows directly.
 */
@Service
public class MachineRegistrationReviewService {

    private static final Logger log = LoggerFactory.getLogger(MachineRegistrationReviewService.class);
    private static final String NOT_PENDING_CODE = "REGISTRATION_NOT_PENDING";

    private final MachineRegistrationRequestRepository registrationRequestRepository;
    private final MachineRepository machineRepository;
    private final OrganizationRepository organizationRepository;
    private final CustomerRepository customerRepository;
    private final UserRepository userRepository;
    private final JdbcTemplate jdbcTemplate;
    private final CustomerService customerService;
    private final MachineService machineService;
    private final OwnerContextService ownerContextService;
    private final TenantGuard tenantGuard;
    private final PermissionEvaluator permissionEvaluator;
    private final AuditLogService auditLogService;
    private final MachineRegistrationRequestMapper mapper;
    private final ObjectMapper objectMapper;

    public MachineRegistrationReviewService(MachineRegistrationRequestRepository registrationRequestRepository,
                                            MachineRepository machineRepository,
                                            OrganizationRepository organizationRepository,
                                            CustomerRepository customerRepository,
                                            UserRepository userRepository,
                                            JdbcTemplate jdbcTemplate,
                                            CustomerService customerService,
                                            MachineService machineService,
                                            OwnerContextService ownerContextService,
                                            TenantGuard tenantGuard,
                                            PermissionEvaluator permissionEvaluator,
                                            AuditLogService auditLogService,
                                            MachineRegistrationRequestMapper mapper,
                                            ObjectMapper objectMapper) {
        this.registrationRequestRepository = registrationRequestRepository;
        this.machineRepository = machineRepository;
        this.organizationRepository = organizationRepository;
        this.customerRepository = customerRepository;
        this.userRepository = userRepository;
        this.jdbcTemplate = jdbcTemplate;
        this.customerService = customerService;
        this.machineService = machineService;
        this.ownerContextService = ownerContextService;
        this.tenantGuard = tenantGuard;
        this.permissionEvaluator = permissionEvaluator;
        this.auditLogService = auditLogService;
        this.mapper = mapper;
        this.objectMapper = objectMapper;
    }

    @Transactional(readOnly = true)
    public Page<MachineRegistrationRequestDto> listRequests(MachineRegistrationStatus status, Pageable pageable) {
        UUID organizationId = requireListOrganizationOrSuperAdmin();
        Pageable orderedPageable = orderedPageable(status, pageable);
        Page<MachineRegistrationRequest> requests = findRequests(organizationId, status, orderedPageable);
        List<MachineRegistrationRequestDto> rows = mapper.toDtos(requests.getContent(), organizationId == null);
        return new PageImpl<>(rows, orderedPageable, requests.getTotalElements());
    }

    @Transactional(readOnly = true)
    public MachineRegistrationPendingCountResponse pendingCount() {
        UUID organizationId = requireListOrganizationOrSuperAdmin();
        long count = organizationId == null
                ? registrationRequestRepository.countByStatus(MachineRegistrationStatus.PENDING)
                : registrationRequestRepository.countByOrganizationIdAndStatus(
                        organizationId, MachineRegistrationStatus.PENDING);
        return new MachineRegistrationPendingCountResponse(count);
    }

    @Transactional
    public MachineRegistrationRequestDto editRequest(UUID id, UpdateMachineRegistrationRequest body) {
        MachineRegistrationRequest request = loadPendingRequestForTenant(id, "edited");
        String customerName = MachineRegistrationService.normalizeCustomerName(body.customerName());
        String mobileNumber = MachineRegistrationService.normalizeMobileNumber(body.mobileNumber());
        findReusableCustomerOrValidateLoginId(request.getOrganizationId(), mobileNumber);

        request.setCustomerName(customerName);
        request.setMobileNumber(mobileNumber);
        request = registrationRequestRepository.save(request);
        auditReviewAction("MACHINE_REGISTRATION_EDITED", request,
                Map.of("fields", "customerName,mobileNumber"));
        log.info("Machine registration request {} edited", id);
        return mapper.toDto(request, false);
    }

    @Transactional
    public MachineRegistrationRequestDto approveRequest(UUID id) {
        MachineRegistrationRequest request = loadPendingRequestForTenant(id, "approved");
        MachineRegistrationService.lockMobileNumber(jdbcTemplate, request.getMobileNumber());
        Machine machine = machineRepository.findByIdForUpdate(request.getMachineId())
                .orElseThrow(() -> new MachineRegistrationConflictException(
                        "MACHINE_NOT_ELIGIBLE", "Machine is no longer eligible for registration."));
        validateMachineStillEligible(machine);

        Customer existingCustomer = findReusableCustomerOrValidateLoginId(
                request.getOrganizationId(), request.getMobileNumber());
        UUID customerId = existingCustomer != null
                ? existingCustomer.getId()
                : createCustomerFromRequest(request).getId();

        machineService.assignMachineToCustomer(machine.getId(), customerId);

        request.setStatus(MachineRegistrationStatus.APPROVED);
        request.setCustomerId(customerId);
        request.setReviewedBy(permissionEvaluator.getCurrentUserId());
        request.setReviewedAt(LocalDateTime.now());
        request = registrationRequestRepository.save(request);

        auditReviewAction("MACHINE_REGISTRATION_APPROVED", request,
                Map.of("customerId", customerId.toString()));
        log.info("Machine registration request {} approved for customer {}", id, customerId);
        return mapper.toDto(request, false);
    }

    @Transactional
    public MachineRegistrationRequestDto rejectRequest(UUID id, RejectMachineRegistrationRequest body) {
        MachineRegistrationRequest request = loadPendingRequestForTenant(id, "rejected");
        String reason = body != null && body.reason() != null && !body.reason().isBlank()
                ? body.reason().trim() : null;

        request.setStatus(MachineRegistrationStatus.REJECTED);
        request.setRejectionReason(reason);
        request.setReviewedBy(permissionEvaluator.getCurrentUserId());
        request.setReviewedAt(LocalDateTime.now());
        request = registrationRequestRepository.save(request);

        auditReviewAction("MACHINE_REGISTRATION_REJECTED", request,
                Map.of("hasReason", reason != null));
        log.info("Machine registration request {} rejected", id);
        return mapper.toDto(request, false);
    }

    private UUID requireListOrganizationOrSuperAdmin() {
        UUID organizationId = ownerContextService.getOrganizationIdOrNull();
        if (organizationId == null && !ownerContextService.isSuperAdmin()) {
            throw new SecurityException("Tenant access denied: no organization context and user is not super_admin");
        }
        return organizationId;
    }

    private Pageable orderedPageable(MachineRegistrationStatus status, Pageable pageable) {
        Sort.Direction direction = status == MachineRegistrationStatus.PENDING
                ? Sort.Direction.ASC : Sort.Direction.DESC;
        return PageRequest.of(pageable.getPageNumber(), pageable.getPageSize(),
                Sort.by(direction, "createdAt"));
    }

    private Page<MachineRegistrationRequest> findRequests(UUID organizationId,
                                                          MachineRegistrationStatus status,
                                                          Pageable pageable) {
        if (organizationId == null) {
            return status == null
                    ? registrationRequestRepository.findAll(pageable)
                    : registrationRequestRepository.findByStatus(status, pageable);
        }
        return status == null
                ? registrationRequestRepository.findByOrganizationId(organizationId, pageable)
                : registrationRequestRepository.findByOrganizationIdAndStatus(organizationId, status, pageable);
    }

    private MachineRegistrationRequest loadPendingRequestForTenant(UUID id, String action) {
        MachineRegistrationRequest request = registrationRequestRepository.findByIdForUpdate(id)
                .orElseThrow(() -> new MachineRegistrationNotFoundException("Registration request not found"));
        if (ownerContextService.isSuperAdmin()) {
            throw new SecurityException("Super-admin registration review access is read-only");
        }
        tenantGuard.validateTenantAccess(request.getOrganizationId());
        if (request.getStatus() != MachineRegistrationStatus.PENDING) {
            throw new MachineRegistrationConflictException(NOT_PENDING_CODE,
                    "Only pending registration requests can be " + action + ".");
        }
        return request;
    }

    private void validateMachineStillEligible(Machine machine) {
        if (machine.getCustomerId() != null || !"IN_STOCK".equals(machine.getStatus())) {
            throw new MachineRegistrationConflictException(
                    "MACHINE_ALREADY_REGISTERED", "Machine is already assigned");
        }
        if (machine.getOrganizationId() == null) {
            throw new MachineRegistrationConflictException(
                    "MACHINE_NOT_ELIGIBLE", "Machine is no longer eligible for registration.");
        }
        Organization organization = organizationRepository.findById(machine.getOrganizationId()).orElse(null);
        if (organization == null || !Boolean.TRUE.equals(organization.getIsActive())) {
            throw new MachineRegistrationConflictException(
                    "MACHINE_NOT_ELIGIBLE", "Machine is no longer eligible for registration.");
        }
    }

    private Customer findReusableCustomerOrValidateLoginId(UUID organizationId, String mobileNumber) {
        List<Customer> matches = customerRepository.findByOrganizationIdAndNormalizedPhone(
                organizationId, mobileNumber);
        if (matches.size() > 1) {
            throw new MachineRegistrationConflictException("DUPLICATE_CUSTOMERS",
                    "More than one customer in this organization uses this mobile number. Fix the duplicate customers first.");
        }
        if (matches.size() == 1) {
            return matches.get(0);
        }
        if (userRepository.existsByEmail(mobileNumber)) {
            throw new MachineRegistrationConflictException("LOGIN_ID_ALREADY_USED",
                    "This mobile number is already used as a login ID by another user.");
        }
        return null;
    }

    private com.yantrago.api.dto.customer.CustomerDto createCustomerFromRequest(
            MachineRegistrationRequest request) {
        CreateCustomerRequest createRequest = new CreateCustomerRequest();
        createRequest.setName(request.getCustomerName());
        createRequest.setPhone(request.getMobileNumber());
        createRequest.setOrganizationId(request.getOrganizationId());
        return customerService.createCustomer(createRequest);
    }

    private void auditReviewAction(String action,
                                   MachineRegistrationRequest request,
                                   Map<String, ?> additionalDetails) {
        Map<String, Object> details = new LinkedHashMap<>();
        details.put("machineUuid", request.getMachineId().toString());
        details.putAll(additionalDetails);
        auditLogService.recordAuditLog(
                action,
                "MACHINE_REGISTRATION_REQUEST",
                request.getId(),
                request.getOrganizationId(),
                permissionEvaluator.getCurrentUserId(),
                null,
                null,
                writeDetailsJson(details));
    }

    private String writeDetailsJson(Map<String, Object> details) {
        try {
            return objectMapper.writeValueAsString(details);
        } catch (Exception ex) {
            return "{}";
        }
    }
}

package com.yantrago.api.service;

import com.yantrago.api.dto.machine.CreateMachineRequest;
import com.yantrago.api.dto.machine.MachineDto;
import com.yantrago.api.dto.machine.MachineStatusDto;
import com.yantrago.api.dto.machine.SimRenewalRequest;
import com.yantrago.api.dto.machine.SimRenewalResponse;
import com.yantrago.api.dto.machine.TelemetryLatestDto;
import com.yantrago.api.dto.machine.UpdateMachineRequest;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.model.AlertRule;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineAssignment;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.repository.AlertRuleRepository;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.DeviceStateRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.TenantGuard;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.GrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.UUID;

/**
 * Machine CRUD service.
 *
 * Super admin: can create/edit/delete machines, assign machines to organizations.
 * Org users: can view machines in their org, assign/unassign machines to customers.
 *
 * Machine ID (human-readable, e.g. YG000001) is auto-generated on creation.
 * Device record (IMEI, SIM, protocol) is created alongside the machine.
 */
@Service
public class MachineService {

    private static final Logger log = LoggerFactory.getLogger(MachineService.class);

    private final MachineRepository machineRepository;
    private final DeviceRepository deviceRepository;
    private final DeviceStateRepository deviceStateRepository;
    private final CustomerRepository customerRepository;
    private final MachineAssignmentRepository machineAssignmentRepository;
    private final OwnerContextService ownerContextService;
    private final TenantGuard tenantGuard;
    private final MachineAccessPolicy machineAccessPolicy;
    private final AlertRuleRepository alertRuleRepository;
    private final SimValidityService simValidityService;
    private final MachineRegistrationRequestRepository machineRegistrationRequestRepository;

    public MachineService(MachineRepository machineRepository,
                          DeviceRepository deviceRepository,
                          DeviceStateRepository deviceStateRepository,
                          CustomerRepository customerRepository,
                          MachineAssignmentRepository machineAssignmentRepository,
                          OwnerContextService ownerContextService,
                          TenantGuard tenantGuard,
                          MachineAccessPolicy machineAccessPolicy,
                          AlertRuleRepository alertRuleRepository,
                          SimValidityService simValidityService,
                          MachineRegistrationRequestRepository machineRegistrationRequestRepository) {
        this.machineRepository = machineRepository;
        this.deviceRepository = deviceRepository;
        this.deviceStateRepository = deviceStateRepository;
        this.customerRepository = customerRepository;
        this.machineAssignmentRepository = machineAssignmentRepository;
        this.ownerContextService = ownerContextService;
        this.tenantGuard = tenantGuard;
        this.machineAccessPolicy = machineAccessPolicy;
        this.alertRuleRepository = alertRuleRepository;
        this.simValidityService = simValidityService;
        this.machineRegistrationRequestRepository = machineRegistrationRequestRepository;
    }

    @Transactional(readOnly = true)
    public Page<MachineDto> listMachines(Pageable pageable) {
        UUID orgId = ownerContextService.getOrganizationIdOrNull();
        if (orgId == null) {
            // Super admin: list all machines
            return machineRepository.findAll(pageable).map(this::toDto);
        }

        // Customer-role users: only see machines assigned to them
        UUID customerUserId = getCurrentUserIdIfCustomer();
        if (customerUserId != null) {
            return customerRepository.findByUserId(customerUserId)
                    .map(customer -> machineRepository
                            .findByOrganizationIdAndCustomerId(orgId, customer.getId(), pageable)
                            .map(this::toDto))
                    .orElseGet(() -> Page.empty(pageable));
        }

        // Org admin / operator: see all machines in their org
        return machineRepository.findByOrganizationId(orgId, pageable).map(this::toDto);
    }

    @Transactional(readOnly = true)
    public Page<MachineDto> listMachinesByCustomer(UUID customerId, Pageable pageable) {
        UUID orgId = ownerContextService.getOrganizationId();
        return machineRepository.findByOrganizationIdAndCustomerId(orgId, customerId, pageable).map(this::toDto);
    }

    @Transactional(readOnly = true)
    public MachineDto getMachine(UUID id) {
        // SEC-02: centralized machine-access policy — org + customer assignment.
        // Replaces the previous ifPresent pattern that failed open when the
        // customer record was absent.
        Machine machine = machineAccessPolicy.loadAndValidate(id);
        return toDto(machine);
    }

    @Transactional(readOnly = true)
    public MachineStatusDto getMachineStatus(UUID id) {
        // SEC-02: customer-level authorization was missing here — a customer
        // could read status for any machine in their org.
        Machine machine = machineAccessPolicy.loadAndValidate(id);
        String fencingState = deviceRepository.findByMachineId(id)
                .flatMap(device -> deviceStateRepository.findById(device.getId()))
                .map(com.yantrago.api.model.DeviceState::getRelayState)
                .orElse("UNKNOWN");
        return new MachineStatusDto(machine.getId(), machine.getStatus(), machine.getIsOnline(),
                machine.getLastSeenAt(), fencingState);
    }

    /**
     * Returns the latest telemetry snapshot for a machine's bound device.
     * Reads from the devices table (V33 columns) which are updated by
     * TelemetryConsumer on every heartbeat/alarm packet.
     *
     * Per AGENTS.md rule 7: tenant isolation enforced via TenantGuard.
     */
    @Transactional(readOnly = true)
    public TelemetryLatestDto getLatestTelemetry(UUID machineId) {
        // SEC-02: customer-level authorization was missing here — a customer
        // could read telemetry for any machine in their org.
        Machine machine = machineAccessPolicy.loadAndValidate(machineId);

        return deviceRepository.findByMachineId(machineId)
                .map(device -> {
                    // device_states rows are created lazily — a device whose
                    // telemetry never carried fencingState and that has sent no
                    // input alarm yet may have no row. Missing row = null input
                    // fields (LEFT JOIN semantics), never an error.
                    com.yantrago.api.model.DeviceState inputState =
                            deviceStateRepository.findById(device.getId()).orElse(null);
                    return new TelemetryLatestDto(
                            device.getBatteryPct(),
                            device.getCharging(),
                            device.getGsmSignal(),
                            device.getVoltage(),
                            device.getIgnitionOn(),
                            device.getIgnitionUpdatedAt(),
                            device.getLastTelemetryAt(),
                            inputState != null ? inputState.getInputChargingState() : null,
                            inputState != null ? inputState.getFenceFaultActive() : null
                    );
                })
                .orElse(new TelemetryLatestDto(null, null, null, null, null, null));
    }

    @Transactional
    public MachineDto createMachine(CreateMachineRequest request) {
        // Validate IMEI uniqueness across platform
        if (request.getImei() != null && !request.getImei().isBlank()) {
            deviceRepository.findByImei(request.getImei()).ifPresent(d -> {
                throw new IllegalArgumentException("Device with this IMEI already exists: " + request.getImei());
            });
        }

        // Generate human-readable machine ID
        String machineId = generateMachineId();

        Machine machine = new Machine();
        machine.setMachineId(machineId);
        machine.setOrganizationId(null); // unassigned inventory — super admin assigns to org later
        machine.setCustomerId(null);
        machine.setName(request.getName());
        machine.setSerialNumber(normalizeEmpty(request.getSerialNumber()));
        machine.setModel(request.getModel());
        machine.setStatus("IN_STOCK");
        machine.setIsOnline(false);

        machine = machineRepository.save(machine);

        // Create device record bound to this machine
        Device device = new Device();
        device.setOrganizationId(null);
        device.setMachineId(machine.getId());
        device.setImei(request.getImei());
        device.setSimNumber(request.getSimNumber());
        device.setProtocolType(request.getProtocolType());
        device.setFirmwareVersion(request.getFirmwareVersion());
        device.setIsActive(true);
        deviceRepository.save(device);

        log.info("Created machine machineId={} id={}", machine.getMachineId(), machine.getId());
        return toDto(machine);
    }

    @Transactional
    public MachineDto updateMachine(UUID id, UpdateMachineRequest request) {
        Machine machine = machineRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + id));
        // Super admin can update any machine; org users cannot (enforced by controller @PreAuthorize)

        if (request.getName() != null) machine.setName(request.getName());
        if (request.getSerialNumber() != null) machine.setSerialNumber(normalizeEmpty(request.getSerialNumber()));
        if (request.getModel() != null) machine.setModel(request.getModel());

        machine = machineRepository.save(machine);

        // Update device fields if provided
        if (request.getImei() != null || request.getSimNumber() != null ||
            request.getProtocolType() != null || request.getFirmwareVersion() != null) {
            Device device = deviceRepository.findByMachineId(machine.getId()).orElse(null);
            if (device != null) {
                if (request.getImei() != null) {
                    // Check IMEI uniqueness if changing
                    if (!request.getImei().equals(device.getImei())) {
                        deviceRepository.findByImei(request.getImei()).ifPresent(d -> {
                            throw new IllegalArgumentException("Device with this IMEI already exists: " + request.getImei());
                        });
                        device.setImei(request.getImei());
                    }
                }
                if (request.getSimNumber() != null) device.setSimNumber(request.getSimNumber());
                if (request.getProtocolType() != null) device.setProtocolType(request.getProtocolType());
                if (request.getFirmwareVersion() != null) device.setFirmwareVersion(request.getFirmwareVersion());
                deviceRepository.save(device);
            }
        }

        log.info("Updated machine id={}", machine.getId());
        return toDto(machine);
    }

    @Transactional
    public void deleteMachine(UUID id) {
        Machine machine = machineRepository.findByIdForUpdate(id)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + id));
        if (machineRegistrationRequestRepository.existsByMachineIdAndStatus(
                machine.getId(), MachineRegistrationStatus.PENDING)) {
            throw new MachineRegistrationConflictException(
                    "MACHINE_REGISTRATION_PENDING",
                    "Cannot delete: this machine has a pending registration request.");
        }
        // Delete associated device
        deviceRepository.findByMachineId(machine.getId()).ifPresent(deviceRepository::delete);
        machineRepository.delete(machine);
        log.info("Deleted machine id={}", id);
    }

    @Transactional
    public MachineDto assignMachineToOrganization(UUID machineId, UUID orgId) {
        Machine machine = machineRepository.findById(machineId)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + machineId));
        machine.setOrganizationId(orgId);
        machine = machineRepository.save(machine);

        // Update device org
        deviceRepository.findByMachineId(machine.getId()).ifPresent(device -> {
            device.setOrganizationId(orgId);
            deviceRepository.save(device);
        });

        log.info("Assigned machine {} to organization {}", machine.getMachineId(), orgId);
        return toDto(machine);
    }

    @Transactional
    public MachineDto assignMachineToCustomer(UUID machineId, UUID customerId) {
        Machine machine = machineRepository.findById(machineId)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + machineId));

        // Validate machine belongs to caller's org (tenant guard)
        UUID orgId = ownerContextService.getOrganizationId();
        tenantGuard.validateTenantAccess(machine.getOrganizationId());

        // Validate customer belongs to same org
        Customer customer = customerRepository.findById(customerId)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + customerId));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());

        // Close any existing active assignment for this machine
        machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machine.getId())
                .ifPresent(assignment -> {
                    assignment.setUnassignedAt(LocalDateTime.now());
                    machineAssignmentRepository.save(assignment);
                });

        // Create new assignment record
        MachineAssignment assignment = new MachineAssignment();
        assignment.setOrganizationId(orgId);
        assignment.setMachineId(machine.getId());
        assignment.setCustomerId(customerId);
        assignment.setAssignedAt(LocalDateTime.now());
        machineAssignmentRepository.save(assignment);

        // Update machine
        machine.setCustomerId(customerId);
        machine.setStatus("ACTIVE");
        machine = machineRepository.save(machine);
        simValidityService.initializeForFirstAssignment(machine, assignment);

        // Auto-create a DISABLED MACHINE_MOVING alert rule for this machine.
        // Per Phase 11 design: theft protection is NOT auto-enabled. The customer
        // must explicitly enable it after installing the machine on their farm,
        // so we don't create a geofence around the shop/transport location.
        createDefaultMovementRule(orgId, machine.getId());

        log.info("Assigned machine {} to customer {} (default movement rule created, disabled)",
                machine.getMachineId(), customerId);
        return toDto(machine);
    }

    @Transactional
    public SimRenewalResponse renewSimPlan(UUID machineId, SimRenewalRequest request) {
        Machine machine = machineRepository.findById(machineId)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + machineId));
        tenantGuard.validateTenantAccess(machine.getOrganizationId());
        return simValidityService.recordRenewal(machine, request);
    }

    @Transactional
    public MachineDto unassignMachineFromCustomer(UUID machineId) {
        Machine machine = machineRepository.findById(machineId)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + machineId));
        tenantGuard.validateTenantAccess(machine.getOrganizationId());

        // Close active assignment
        machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machine.getId())
                .ifPresent(assignment -> {
                    assignment.setUnassignedAt(LocalDateTime.now());
                    machineAssignmentRepository.save(assignment);
                });

        machine.setCustomerId(null);
        machine.setStatus("IN_STOCK");
        machine = machineRepository.save(machine);

        // Remove auto-created MACHINE_MOVING rule (if it exists) so the next
        // customer starts fresh. Only delete rules with the default name to
        // avoid removing customer-customized rules.
        alertRuleRepository.findAllRulesByTypeAndMachine(
                machine.getOrganizationId(), machine.getId(), "MACHINE_MOVING"
        ).stream()
                .filter(r -> "Theft Protection — Movement".equals(r.getName()))
                .forEach(alertRuleRepository::delete);

        log.info("Unassigned machine {} from customer", machine.getMachineId());
        return toDto(machine);
    }

    /**
     * Creates a default MACHINE_MOVING alert rule (DISABLED) for a machine.
     *
     * Per Phase 11 design: the rule is created in DISABLED state. The customer
     * must explicitly enable theft protection after installing the machine
     * on their farm. This prevents false alerts during transport from shop
     * to farm. Default threshold: speed > 10 km/h.
     */
    private void createDefaultMovementRule(UUID orgId, UUID machineId) {
        try {
            AlertRule rule = new AlertRule();
            rule.setOrganizationId(orgId);
            rule.setMachineId(machineId);
            rule.setName("Theft Protection — Movement");
            rule.setAlertType("MACHINE_MOVING");
            rule.setConditionConfig("{\"metric\":\"speed\",\"operator\":\"GT\",\"threshold\":10}");
            rule.setSeverity("CRITICAL");
            rule.setIsActive(false); // DISABLED — customer enables after installation
            rule.setSustainMinutes(0);
            rule.setRecoveryMinutes(1);
            rule.setRuleVersion(1);
            alertRuleRepository.save(rule);
            log.info("Auto-created DISABLED MACHINE_MOVING rule for machine={}", machineId);
        } catch (Exception e) {
            log.warn("Could not auto-create movement rule for machine={}: {}", machineId, e.getMessage());
        }
    }

    /**
     * Returns the current user's UUID if they have the 'customer' role, otherwise null.
     * Used to restrict machine visibility for customer-role mobile app users.
     */
    private UUID getCurrentUserIdIfCustomer() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !auth.isAuthenticated()) {
            return null;
        }
        boolean isCustomer = auth.getAuthorities().stream()
                .map(GrantedAuthority::getAuthority)
                .anyMatch(a -> "ROLE_CUSTOMER".equals(a));
        if (!isCustomer) {
            return null;
        }
        Object principal = auth.getPrincipal();
        return principal instanceof UUID ? (UUID) principal : null;
    }

    /**
     * Convert empty or blank strings to NULL so that PostgreSQL unique
     * indexes with IS NOT NULL conditions do not treat '' as a real value.
     */
    private String normalizeEmpty(String value) {
        if (value == null || value.isBlank()) return null;
        return value;
    }

    private String generateMachineId() {
        // Only consider IDs matching the YG###### numeric format.
        // Non-numeric IDs (e.g. "YG-SIM-01") are excluded so parsing
        // never fails with NumberFormatException.
        String maxId = machineRepository.findMaxNumericMachineId();
        if (maxId == null || maxId.length() < 3) {
            return "YG000001";
        }
        try {
            String numPart = maxId.substring(2); // remove "YG"
            int next = Integer.parseInt(numPart) + 1;
            return "YG" + String.format("%06d", next);
        } catch (NumberFormatException e) {
            log.warn("Could not parse numeric machine_id '{}', falling back to YG000001", maxId);
            return "YG000001";
        }
    }

    private MachineDto toDto(Machine m) {
        MachineDto dto = new MachineDto(
                m.getId(),
                m.getMachineId(),
                m.getOrganizationId(),
                m.getCustomerId(),
                m.getName(),
                m.getSerialNumber(),
                m.getModel(),
                m.getStatus(),
                m.getIsOnline(),
                m.getLastSeenAt(),
                m.getCreatedAt(),
                m.getUpdatedAt()
        );
        // Populate device fields
        deviceRepository.findByMachineId(m.getId()).ifPresent(device -> {
            dto.setImei(device.getImei());
            dto.setSimNumber(device.getSimNumber());
            dto.setSimExpiryDate(device.getSimExpiryDate());
            dto.setProtocolType(device.getProtocolType());
            dto.setFirmwareVersion(device.getFirmwareVersion());
            // Populate latest telemetry state from device record (V33/V35 columns)
            dto.setBatteryPct(device.getBatteryPct());
            dto.setCharging(device.getCharging());
            dto.setGsmSignal(device.getGsmSignal());
            dto.setVoltage(device.getVoltage());
            dto.setIgnitionOn(device.getIgnitionOn());
            dto.setIgnitionUpdatedAt(device.getIgnitionUpdatedAt());
            dto.setLastTelemetryAt(device.getLastTelemetryAt());
            deviceStateRepository.findById(device.getId())
                    .ifPresent(state -> dto.setFencingState(state.getRelayState()));
        });
        // Populate customer name if assigned
        if (m.getCustomerId() != null) {
            customerRepository.findById(m.getCustomerId())
                    .ifPresent(customer -> dto.setCustomerName(customer.getName()));
        }
        return dto;
    }
}

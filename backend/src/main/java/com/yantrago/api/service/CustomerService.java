package com.yantrago.api.service;

import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.dto.customer.CustomerDto;
import com.yantrago.api.dto.customer.UpdateCustomerRequest;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineAssignment;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.TenantGuard;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

/**
 * Customer CRUD service.
 *
 * Creating a customer also auto-creates a user account (role=customer)
 * so the customer can log in to the mobile app with their phone number.
 * Default password: "yantrago" (BCrypt hashed).
 */
@Service
public class CustomerService {

    private static final Logger log = LoggerFactory.getLogger(CustomerService.class);
    private static final String DEFAULT_CUSTOMER_PASSWORD = "yantrago";

    private final CustomerRepository customerRepository;
    private final MachineRepository machineRepository;
    private final MachineAssignmentRepository machineAssignmentRepository;
    private final UserRepository userRepository;
    private final RoleRepository roleRepository;
    private final OwnerContextService ownerContextService;
    private final TenantGuard tenantGuard;
    private final PasswordEncoder passwordEncoder;
    private final JdbcTemplate jdbcTemplate;
    private final SessionRevocationService sessionRevocationService;
    private final UserErasureService userErasureService;
    private final AuditLogService auditLogService;
    private final NotificationPreferenceSeeder notificationPreferenceSeeder;
    private final SimValidityService simValidityService;
    private final MachineRegistrationRequestRepository machineRegistrationRequestRepository;
    private final boolean forcePasswordChangeEnabled;

    public CustomerService(CustomerRepository customerRepository,
                           MachineRepository machineRepository,
                           MachineAssignmentRepository machineAssignmentRepository,
                           UserRepository userRepository,
                           RoleRepository roleRepository,
                           OwnerContextService ownerContextService,
                           TenantGuard tenantGuard,
                           PasswordEncoder passwordEncoder,
                           JdbcTemplate jdbcTemplate,
                           SessionRevocationService sessionRevocationService,
                           UserErasureService userErasureService,
                           AuditLogService auditLogService,
                           NotificationPreferenceSeeder notificationPreferenceSeeder,
                           SimValidityService simValidityService,
                           MachineRegistrationRequestRepository machineRegistrationRequestRepository,
                           @Value("${security.force-password-change.enabled:false}")
                           boolean forcePasswordChangeEnabled) {
        this.customerRepository = customerRepository;
        this.machineRepository = machineRepository;
        this.machineAssignmentRepository = machineAssignmentRepository;
        this.userRepository = userRepository;
        this.roleRepository = roleRepository;
        this.ownerContextService = ownerContextService;
        this.tenantGuard = tenantGuard;
        this.passwordEncoder = passwordEncoder;
        this.jdbcTemplate = jdbcTemplate;
        this.sessionRevocationService = sessionRevocationService;
        this.userErasureService = userErasureService;
        this.auditLogService = auditLogService;
        this.notificationPreferenceSeeder = notificationPreferenceSeeder;
        this.simValidityService = simValidityService;
        this.machineRegistrationRequestRepository = machineRegistrationRequestRepository;
        this.forcePasswordChangeEnabled = forcePasswordChangeEnabled;
    }

    @Transactional(readOnly = true)
    public Page<CustomerDto> listCustomers(Pageable pageable) {
        UUID orgId = ownerContextService.getOrganizationIdOrNull();
        if (orgId == null) {
            // Super admin: list all
            return customerRepository.findAll(pageable).map(this::toDto);
        }
        return customerRepository.findByOrganizationId(orgId, pageable).map(this::toDto);
    }

    @Transactional(readOnly = true)
    public CustomerDto getCustomer(UUID id) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());
        return toDto(customer);
    }

    @Transactional
    public CustomerDto createCustomer(CreateCustomerRequest request) {
        // Org admins: orgId comes from JWT (rule 7/8).
        // Super admin: orgId comes from the request body (platform-level user managing multiple orgs).
        UUID orgId = ownerContextService.getOrganizationIdOrNull();
        if (orgId == null) {
            orgId = request.getOrganizationId();
            if (orgId == null) {
                throw new IllegalArgumentException("organizationId is required when creating a customer as super_admin");
            }
        }

        // Check for duplicate phone in same org
        customerRepository.findByOrganizationIdAndPhone(orgId, request.getPhone())
                .ifPresent(c -> {
                    throw new IllegalArgumentException("Customer with this phone number already exists in this organization");
                });

        // Create user account for mobile app login (email = phone)
        User user = new User();
        user.setOrganizationId(orgId);
        user.setEmail(request.getPhone()); // phone is used as login ID
        user.setPasswordHash(passwordEncoder.encode(DEFAULT_CUSTOMER_PASSWORD));
        user.setFullName(request.getName());
        user.setPhone(request.getPhone());
        user.setIsActive(true);
        user.setIsLocked(false);
        user.setMustChangePassword(forcePasswordChangeEnabled);
        User savedUser = userRepository.saveAndFlush(user);

        // Assign 'customer' role
        roleRepository.findByName("customer").ifPresent(role -> {
            jdbcTemplate.update("INSERT INTO user_roles (user_id, role_id) VALUES (?, ?) ON CONFLICT DO NOTHING",
                    savedUser.getId(), role.getId());
        });

        // Seed default notification preferences — matches UserService.createUser so
        // customer logins get the same rows as staff accounts (audit consistency).
        notificationPreferenceSeeder.seedDefaults(savedUser.getId(), orgId);

        // Create customer record linked to user
        Customer customer = new Customer();
        customer.setOrganizationId(orgId);
        customer.setUserId(savedUser.getId());
        customer.setName(request.getName());
        customer.setEmail(request.getEmail());
        customer.setPhone(request.getPhone());
        customer.setAddress(request.getAddress());
        customer.setLatitude(request.getLatitude());
        customer.setLongitude(request.getLongitude());
        customer.setIsActive(true);
        customer = customerRepository.save(customer);

        // Assign machine if provided
        if (request.getAssignedMachineId() != null) {
            assignMachineToCustomer(request.getAssignedMachineId(), customer.getId());
        }

        log.info("Created customer id={} orgId={} userId={}", customer.getId(), orgId, user.getId());
        return toDto(customer);
    }

    @Transactional
    public CustomerDto updateCustomer(UUID id, UpdateCustomerRequest request) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());

        if (request.getName() != null) customer.setName(request.getName());
        if (request.getEmail() != null) customer.setEmail(request.getEmail());
        if (request.getPhone() != null) customer.setPhone(request.getPhone());
        if (request.getAddress() != null) customer.setAddress(request.getAddress());
        if (request.getLatitude() != null) customer.setLatitude(request.getLatitude());
        if (request.getLongitude() != null) customer.setLongitude(request.getLongitude());
        if (request.getIsActive() != null) customer.setIsActive(request.getIsActive());

        // Sync user active status
        if (request.getIsActive() != null && customer.getUserId() != null) {
            userRepository.findById(customer.getUserId()).ifPresent(u -> {
                Boolean prevActive = u.getIsActive();
                u.setIsActive(request.getIsActive());
                userRepository.save(u);
                // SEC-04: revoke sessions when the linked user is deactivated
                // (or reactivated after being deactivated).
                if (prevActive != null && !prevActive.equals(request.getIsActive())) {
                    sessionRevocationService.revokeAllSessions(u.getId());
                    log.info("SEC-04: revoked sessions for user={} (customer activeChanged)", u.getId());
                }
            });
        }

        customer = customerRepository.save(customer);

        // Assign the requested machine without removing the customer's other machines.
        if (request.getAssignedMachineId() != null) {
            if (request.getAssignedMachineId().equals(new UUID(0, 0))) {
                unassignCurrentMachine(customer.getId());
            } else {
                assignMachineToCustomer(request.getAssignedMachineId(), customer.getId());
            }
        }

        log.info("Updated customer id={}", customer.getId());
        return toDto(customer);
    }

    /**
     * PLAY-06: real erasure — the customer record is deleted and the
     * linked user account's personal data is physically removed
     * (name/email/phone/credentials/sessions/push tokens/notifications/
     * login metadata). Only pseudonymous audit and command records are
     * retained, per the documented retention policy.
     */
    @Transactional
    public void deleteCustomer(UUID id) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());

        // Unassign any linked machines
        unassignCurrentMachine(customer.getId());

        // Erase the linked user's personal data (tombstones the account;
        // sessions are revoked inside eraseUserPersonalData).
        if (customer.getUserId() != null) {
            userErasureService.eraseUserPersonalData(customer.getUserId());
        }

        machineRegistrationRequestRepository.deleteForCustomerErasure(
                customer.getId(), customer.getOrganizationId(),
                normalizePhoneForRegistrationErasure(customer.getPhone()));
        customerRepository.delete(customer);
        auditLogService.recordAuditLog("ACCOUNT_ERASED", "CUSTOMER", id, null, null,
                "{\"reason\":\"admin-initiated deletion\"}");
        log.info("PLAY-06: deleted customer id={} and erased linked user data", id);
    }

    @Transactional
    public CustomerDto activateCustomer(UUID id) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());
        customer.setIsActive(true);
        customer = customerRepository.save(customer);

        // Activate linked user
        if (customer.getUserId() != null) {
            userRepository.findById(customer.getUserId()).ifPresent(u -> {
                u.setIsActive(true);
                userRepository.save(u);
            });
        }

        log.info("Activated customer id={}", id);
        return toDto(customer);
    }

    @Transactional
    public CustomerDto deactivateCustomer(UUID id) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());
        customer.setIsActive(false);
        customer = customerRepository.save(customer);

        // Deactivate linked user
        if (customer.getUserId() != null) {
            userRepository.findById(customer.getUserId()).ifPresent(u -> {
                u.setIsActive(false);
                userRepository.save(u);
            });
            // SEC-04: revoke all sessions for the deactivated customer's user.
            sessionRevocationService.revokeAllSessions(customer.getUserId());
        }

        log.info("Deactivated customer id={}", id);
        return toDto(customer);
    }

    @Transactional
    public void resetCustomerPassword(UUID id) {
        Customer customer = customerRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Customer not found: " + id));
        tenantGuard.validateTenantAccess(customer.getOrganizationId());

        if (customer.getUserId() != null) {
            userRepository.findById(customer.getUserId()).ifPresent(u -> {
                u.setPasswordHash(passwordEncoder.encode(DEFAULT_CUSTOMER_PASSWORD));
                u.setMustChangePassword(forcePasswordChangeEnabled);
                userRepository.save(u);
            });
            // SEC-04: a password reset must invalidate existing sessions.
            sessionRevocationService.revokeAllSessions(customer.getUserId());
        }

        log.info("Reset password for customer id={}", id);
    }

    private String normalizePhoneForRegistrationErasure(String phone) {
        if (phone == null) {
            return null;
        }
        try {
            return MachineRegistrationService.normalizeMobileNumber(phone);
        } catch (IllegalArgumentException ex) {
            return null;
        }
    }

    private void assignMachineToCustomer(UUID machineId, UUID customerId) {
        Machine machine = machineRepository.findById(machineId)
                .orElseThrow(() -> new IllegalArgumentException("Machine not found: " + machineId));
        tenantGuard.validateTenantAccess(machine.getOrganizationId());

        // Close any existing active assignment for this machine, then record
        // the new one — notification fan-out reads machine_assignments, so
        // machines.customer_id alone is not enough.
        Optional<MachineAssignment> activeAssignment =
                machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machine.getId());
        if (activeAssignment.isPresent() && customerId.equals(activeAssignment.get().getCustomerId())) {
            if (!customerId.equals(machine.getCustomerId()) || !"ACTIVE".equals(machine.getStatus())) {
                machine.setCustomerId(customerId);
                machine.setStatus("ACTIVE");
                machineRepository.save(machine);
            }
            log.info("Machine {} is already assigned to customer {}", machine.getMachineId(), customerId);
            return;
        }
        activeAssignment.ifPresent(assignment -> {
            assignment.setUnassignedAt(LocalDateTime.now());
            machineAssignmentRepository.save(assignment);
        });

        MachineAssignment assignment = new MachineAssignment();
        assignment.setOrganizationId(machine.getOrganizationId());
        assignment.setMachineId(machine.getId());
        assignment.setCustomerId(customerId);
        assignment.setAssignedAt(LocalDateTime.now());
        machineAssignmentRepository.save(assignment);

        machine.setCustomerId(customerId);
        machine.setStatus("ACTIVE");
        machineRepository.save(machine);
        simValidityService.initializeForFirstAssignment(machine, assignment);
        log.info("Assigned machine {} to customer {}", machine.getMachineId(), customerId);
    }

    private void unassignCurrentMachine(UUID customerId) {
        // Find machines assigned to this customer and unassign
        machineRepository.findAll().stream()
                .filter(m -> customerId.equals(m.getCustomerId()))
                .forEach(m -> {
                    // Close the active assignment row too, otherwise
                    // notifications keep resolving the old customer.
                    machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(m.getId())
                            .ifPresent(assignment -> {
                                assignment.setUnassignedAt(LocalDateTime.now());
                                machineAssignmentRepository.save(assignment);
                            });
                    m.setCustomerId(null);
                    m.setStatus("IN_STOCK");
                    machineRepository.save(m);
                    log.info("Unassigned machine {} from customer {}", m.getMachineId(), customerId);
                });
    }

    private CustomerDto toDto(Customer c) {
        CustomerDto dto = new CustomerDto(
                c.getId(),
                c.getOrganizationId(),
                c.getUserId(),
                c.getName(),
                c.getEmail(),
                c.getPhone(),
                c.getAddress(),
                c.getLatitude(),
                c.getLongitude(),
                c.getIsActive()
        );
        // Find assigned machine
        machineRepository.findAll().stream()
                .filter(m -> c.getId().equals(m.getCustomerId()))
                .findFirst()
                .ifPresent(m -> {
                    dto.setAssignedMachineId(m.getId());
                    dto.setAssignedMachineName(m.getName());
                    dto.setAssignedMachineCode(m.getMachineId());
                });
        return dto;
    }
}

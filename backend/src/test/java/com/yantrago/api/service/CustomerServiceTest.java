package com.yantrago.api.service;

import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.dto.customer.UpdateCustomerRequest;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineAssignment;
import com.yantrago.api.model.Role;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Unit tests for CustomerService customer creation.
 *
 * Regression coverage for the empty notification-settings defect: customer
 * logins were created without any notification preference rows because
 * CustomerService bypassed the seeding that UserService performs. The test
 * verifies the seeder is invoked for the newly created login account.
 */
class CustomerServiceTest {

    private CustomerRepository customerRepository;
    private MachineRepository machineRepository;
    private MachineAssignmentRepository machineAssignmentRepository;
    private UserRepository userRepository;
    private RoleRepository roleRepository;
    private OwnerContextService ownerContextService;
    private PasswordEncoder passwordEncoder;
    private NotificationPreferenceSeeder notificationPreferenceSeeder;
    private CustomerService customerService;

    private final UUID orgId = UUID.randomUUID();
    private final UUID newUserId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        customerRepository = mock(CustomerRepository.class);
        machineRepository = mock(MachineRepository.class);
        machineAssignmentRepository = mock(MachineAssignmentRepository.class);
        userRepository = mock(UserRepository.class);
        roleRepository = mock(RoleRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        passwordEncoder = mock(PasswordEncoder.class);
        notificationPreferenceSeeder = mock(NotificationPreferenceSeeder.class);

        customerService = customerService(false);

        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(orgId);
        when(customerRepository.findByOrganizationIdAndPhone(any(), any())).thenReturn(Optional.empty());
        when(passwordEncoder.encode(any())).thenReturn("hashed");
        when(roleRepository.findByName("customer")).thenReturn(Optional.of(new Role()));

        User savedUser = new User();
        savedUser.setId(newUserId);
        when(userRepository.saveAndFlush(any())).thenReturn(savedUser);
        when(customerRepository.save(any())).thenAnswer(invocation -> {
            Customer c = invocation.getArgument(0);
            if (c.getId() == null) {
                c.setId(UUID.randomUUID());
            }
            return c;
        });
    }

    @Test
    @DisplayName("Creating a customer seeds default notification preferences for the login account")
    void createCustomer_seedsNotificationPreferences() {
        CreateCustomerRequest request = new CreateCustomerRequest();
        request.setName("Test Customer");
        request.setPhone("1111133333");

        customerService.createCustomer(request);

        verify(notificationPreferenceSeeder).seedDefaults(newUserId, orgId);
    }

    @Test
    @DisplayName("Customer record is linked to the seeded login account")
    void createCustomer_linksUserAccount() {
        CreateCustomerRequest request = new CreateCustomerRequest();
        request.setName("Test Customer");
        request.setPhone("1111133333");

        customerService.createCustomer(request);

        verify(customerRepository).save(org.mockito.ArgumentMatchers.argThat(
                c -> newUserId.equals(c.getUserId()) && orgId.equals(c.getOrganizationId())));
    }

    @Test
    @DisplayName("Updating a customer with another machine keeps existing machine assignments")
    void updateCustomer_assignsAdditionalMachineWithoutUnassigningExisting() {
        UUID customerId = UUID.randomUUID();
        UUID existingMachineId = UUID.randomUUID();
        UUID newMachineId = UUID.randomUUID();
        Customer customer = customer(customerId);
        Machine existingMachine = machine(existingMachineId, "YG000016");
        existingMachine.setCustomerId(customerId);
        existingMachine.setStatus("ACTIVE");
        Machine newMachine = machine(newMachineId, "YG000017");
        UpdateCustomerRequest request = new UpdateCustomerRequest();
        request.setAssignedMachineId(newMachineId);

        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(machineRepository.findById(newMachineId)).thenReturn(Optional.of(newMachine));
        when(machineRepository.findAll()).thenReturn(List.of(existingMachine, newMachine));
        when(machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(newMachineId))
                .thenReturn(Optional.empty());

        customerService.updateCustomer(customerId, request);

        assertEquals(customerId, existingMachine.getCustomerId());
        assertEquals("ACTIVE", existingMachine.getStatus());
        assertEquals(customerId, newMachine.getCustomerId());
        assertEquals("ACTIVE", newMachine.getStatus());
        verify(machineRepository, never()).save(existingMachine);
        verify(machineAssignmentRepository).save(argThat(assignment ->
                newMachineId.equals(assignment.getMachineId())
                        && customerId.equals(assignment.getCustomerId())
                        && assignment.getUnassignedAt() == null));
    }

    @Test
    @DisplayName("Assigning the same machine again does not close and recreate the assignment")
    void updateCustomer_sameMachineAssignment_isIdempotent() {
        UUID customerId = UUID.randomUUID();
        UUID machineId = UUID.randomUUID();
        Customer customer = customer(customerId);
        Machine machine = machine(machineId, "YG000016");
        machine.setCustomerId(customerId);
        machine.setStatus("ACTIVE");
        MachineAssignment activeAssignment = new MachineAssignment();
        activeAssignment.setMachineId(machineId);
        activeAssignment.setCustomerId(customerId);
        UpdateCustomerRequest request = new UpdateCustomerRequest();
        request.setAssignedMachineId(machineId);

        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(machineRepository.findById(machineId)).thenReturn(Optional.of(machine));
        when(machineRepository.findAll()).thenReturn(List.of(machine));
        when(machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machineId))
                .thenReturn(Optional.of(activeAssignment));

        customerService.updateCustomer(customerId, request);

        assertNull(activeAssignment.getUnassignedAt());
        verify(machineAssignmentRepository, never()).save(any());
        verify(machineRepository, never()).save(machine);
    }

    @Test
    @DisplayName("Zero machine UUID remains an explicit unassign request")
    void updateCustomer_zeroMachineUuid_unassignsExistingMachines() {
        UUID customerId = UUID.randomUUID();
        UUID machineId = UUID.randomUUID();
        Customer customer = customer(customerId);
        Machine machine = machine(machineId, "YG000016");
        machine.setCustomerId(customerId);
        machine.setStatus("ACTIVE");
        MachineAssignment activeAssignment = new MachineAssignment();
        activeAssignment.setMachineId(machineId);
        activeAssignment.setCustomerId(customerId);
        UpdateCustomerRequest request = new UpdateCustomerRequest();
        request.setAssignedMachineId(new UUID(0, 0));

        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(machineRepository.findAll()).thenReturn(List.of(machine));
        when(machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machineId))
                .thenReturn(Optional.of(activeAssignment));

        customerService.updateCustomer(customerId, request);

        assertNull(machine.getCustomerId());
        assertEquals("IN_STOCK", machine.getStatus());
        assertNotNull(activeAssignment.getUnassignedAt());
        verify(machineAssignmentRepository).save(activeAssignment);
    }

    private CustomerService customerService(boolean forcePasswordChangeEnabled) {
        return new CustomerService(customerRepository,
                machineRepository, machineAssignmentRepository,
                userRepository, roleRepository, ownerContextService,
                mock(TenantGuard.class), passwordEncoder, mock(JdbcTemplate.class),
                mock(SessionRevocationService.class), mock(UserErasureService.class),
                mock(AuditLogService.class), notificationPreferenceSeeder,
                mock(SimValidityService.class), mock(MachineRegistrationRequestRepository.class),
                forcePasswordChangeEnabled);
    }

    private Customer customer(UUID id) {
        Customer customer = new Customer();
        customer.setId(id);
        customer.setOrganizationId(orgId);
        customer.setName("Test Customer");
        customer.setPhone("1111133333");
        customer.setIsActive(true);
        return customer;
    }

    private Machine machine(UUID id, String machineCode) {
        Machine machine = new Machine();
        machine.setId(id);
        machine.setOrganizationId(orgId);
        machine.setMachineId(machineCode);
        machine.setName(machineCode);
        return machine;
    }
}

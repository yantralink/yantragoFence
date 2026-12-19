package com.yantrago.api.service;

import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.repository.AlertRuleRepository;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.DeviceStateRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.InOrder;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineRegistrationDeletionGuardsTest {

    private MachineRepository machineRepository;
    private DeviceRepository deviceRepository;
    private CustomerRepository customerRepository;
    private MachineRegistrationRequestRepository registrationRequestRepository;
    private UserErasureService userErasureService;
    private MachineService machineService;
    private CustomerService customerService;

    @BeforeEach
    void setUp() {
        machineRepository = mock(MachineRepository.class);
        deviceRepository = mock(DeviceRepository.class);
        customerRepository = mock(CustomerRepository.class);
        registrationRequestRepository = mock(MachineRegistrationRequestRepository.class);
        userErasureService = mock(UserErasureService.class);

        machineService = new MachineService(
                machineRepository, deviceRepository, mock(DeviceStateRepository.class),
                customerRepository, mock(MachineAssignmentRepository.class),
                mock(OwnerContextService.class), mock(TenantGuard.class), mock(MachineAccessPolicy.class),
                mock(AlertRuleRepository.class), mock(SimValidityService.class), registrationRequestRepository);

        customerService = new CustomerService(
                customerRepository, machineRepository, mock(MachineAssignmentRepository.class),
                mock(UserRepository.class), mock(RoleRepository.class), mock(OwnerContextService.class),
                mock(TenantGuard.class), mock(PasswordEncoder.class), mock(JdbcTemplate.class),
                mock(SessionRevocationService.class), userErasureService, mock(AuditLogService.class),
                mock(NotificationPreferenceSeeder.class), mock(SimValidityService.class),
                registrationRequestRepository, false);
    }

    @Test
    @DisplayName("Machine deletion is refused while a registration request is pending")
    void deleteMachine_pendingRegistrationConflicts() {
        UUID machineUuid = UUID.randomUUID();
        Machine machine = new Machine();
        machine.setId(machineUuid);
        when(machineRepository.findByIdForUpdate(machineUuid)).thenReturn(Optional.of(machine));
        when(registrationRequestRepository.existsByMachineIdAndStatus(
                machineUuid, MachineRegistrationStatus.PENDING)).thenReturn(true);

        MachineRegistrationConflictException ex = assertThrows(
                MachineRegistrationConflictException.class,
                () -> machineService.deleteMachine(machineUuid));

        assertEquals("MACHINE_REGISTRATION_PENDING", ex.getErrorCode());
        assertEquals("Cannot delete: this machine has a pending registration request.", ex.getMessage());
        verify(machineRepository, never()).delete(machine);
    }

    @Test
    @DisplayName("Machine deletion still works when no registration request is pending")
    void deleteMachine_withoutPendingRegistrationDeletesMachineAndDevice() {
        UUID machineUuid = UUID.randomUUID();
        Machine machine = new Machine();
        machine.setId(machineUuid);
        Device device = new Device();
        when(machineRepository.findByIdForUpdate(machineUuid)).thenReturn(Optional.of(machine));
        when(registrationRequestRepository.existsByMachineIdAndStatus(
                machineUuid, MachineRegistrationStatus.PENDING)).thenReturn(false);
        when(deviceRepository.findByMachineId(machineUuid)).thenReturn(Optional.of(device));

        machineService.deleteMachine(machineUuid);

        verify(deviceRepository).delete(device);
        verify(machineRepository).delete(machine);
    }

    @Test
    @DisplayName("Customer erasure deletes linked and same-mobile registration requests before the customer row")
    void deleteCustomer_deletesRegistrationRequestsBeforeCustomer() {
        UUID customerId = UUID.randomUUID();
        UUID organizationId = UUID.randomUUID();
        UUID userId = UUID.randomUUID();
        Customer customer = new Customer();
        customer.setId(customerId);
        customer.setOrganizationId(organizationId);
        customer.setUserId(userId);
        customer.setPhone("+91 98765 43210");
        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(machineRepository.findAll()).thenReturn(List.of());

        customerService.deleteCustomer(customerId);

        verify(registrationRequestRepository).deleteForCustomerErasure(
                customerId, organizationId, "9876543210");
        InOrder ordered = inOrder(userErasureService, registrationRequestRepository, customerRepository);
        ordered.verify(userErasureService).eraseUserPersonalData(userId);
        ordered.verify(registrationRequestRepository).deleteForCustomerErasure(
                customerId, organizationId, "9876543210");
        ordered.verify(customerRepository).delete(customer);
    }

    @Test
    @DisplayName("Customer erasure still completes for legacy phone values that cannot be normalized")
    void deleteCustomer_invalidLegacyPhoneStillDeletesLinkedRequests() {
        UUID customerId = UUID.randomUUID();
        UUID organizationId = UUID.randomUUID();
        Customer customer = new Customer();
        customer.setId(customerId);
        customer.setOrganizationId(organizationId);
        customer.setPhone("not-a-phone");
        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(machineRepository.findAll()).thenReturn(List.of());

        customerService.deleteCustomer(customerId);

        verify(registrationRequestRepository).deleteForCustomerErasure(customerId, organizationId, null);
        verify(customerRepository).delete(customer);
    }
}

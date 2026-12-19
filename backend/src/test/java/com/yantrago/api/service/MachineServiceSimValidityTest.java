package com.yantrago.api.service;

import com.yantrago.api.dto.machine.MachineDto;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineAssignment;
import com.yantrago.api.repository.AlertRuleRepository;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.DeviceStateRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineServiceSimValidityTest {

    private MachineRepository machineRepository;
    private DeviceRepository deviceRepository;
    private CustomerRepository customerRepository;
    private MachineAssignmentRepository machineAssignmentRepository;
    private OwnerContextService ownerContextService;
    private MachineAccessPolicy machineAccessPolicy;
    private SimValidityService simValidityService;
    private MachineService machineService;

    private final UUID machineId = UUID.randomUUID();
    private final UUID customerId = UUID.randomUUID();
    private final UUID organizationId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        machineRepository = mock(MachineRepository.class);
        deviceRepository = mock(DeviceRepository.class);
        customerRepository = mock(CustomerRepository.class);
        machineAssignmentRepository = mock(MachineAssignmentRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        machineAccessPolicy = mock(MachineAccessPolicy.class);
        simValidityService = mock(SimValidityService.class);

        machineService = new MachineService(
                machineRepository,
                deviceRepository,
                mock(DeviceStateRepository.class),
                customerRepository,
                machineAssignmentRepository,
                ownerContextService,
                mock(TenantGuard.class),
                machineAccessPolicy,
                mock(AlertRuleRepository.class),
                simValidityService,
                mock(MachineRegistrationRequestRepository.class));
    }

    @Test
    void assignMachineToCustomer_initializesSimValidityUsingCreatedAssignment() {
        Machine machine = machine();
        Customer customer = new Customer();
        customer.setId(customerId);
        customer.setOrganizationId(organizationId);
        when(machineRepository.findById(machineId)).thenReturn(Optional.of(machine));
        when(customerRepository.findById(customerId)).thenReturn(Optional.of(customer));
        when(ownerContextService.getOrganizationId()).thenReturn(organizationId);
        when(machineAssignmentRepository.findByMachineIdAndUnassignedAtIsNull(machineId))
                .thenReturn(Optional.empty());
        when(machineRepository.save(any(Machine.class))).thenAnswer(invocation -> invocation.getArgument(0));

        machineService.assignMachineToCustomer(machineId, customerId);

        ArgumentCaptor<MachineAssignment> captor = ArgumentCaptor.forClass(MachineAssignment.class);
        verify(machineAssignmentRepository).save(captor.capture());
        MachineAssignment assignment = captor.getValue();
        assertEquals(organizationId, assignment.getOrganizationId());
        assertEquals(machineId, assignment.getMachineId());
        assertEquals(customerId, assignment.getCustomerId());
        assertNotNull(assignment.getAssignedAt());
        verify(simValidityService).initializeForFirstAssignment(machine, assignment);
    }

    @Test
    void getMachine_returnsNullSimExpiryWhenMachineHasNoDeviceExpiry() {
        Machine machine = machine();
        when(machineAccessPolicy.loadAndValidate(machineId)).thenReturn(machine);
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.empty());

        MachineDto result = machineService.getMachine(machineId);

        assertNull(result.getSimExpiryDate());
    }

    private Machine machine() {
        Machine machine = new Machine();
        machine.setId(machineId);
        machine.setOrganizationId(organizationId);
        machine.setMachineId("YG000001");
        machine.setName("Tractor-01");
        machine.setStatus("IN_STOCK");
        return machine;
    }
}

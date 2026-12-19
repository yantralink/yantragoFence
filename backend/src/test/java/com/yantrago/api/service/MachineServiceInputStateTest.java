package com.yantrago.api.service;

import com.yantrago.api.dto.machine.TelemetryLatestDto;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.DeviceState;
import com.yantrago.api.model.Machine;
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
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * Tests that the REST telemetry snapshot exposes the input-driven states
 * (inputChargingState / fenceFaultActive) from device_states with LEFT JOIN
 * semantics — docs/FENCE_FAULT_AC_INPUT_DESIGN.md Phase 2.
 */
class MachineServiceInputStateTest {

    private DeviceRepository deviceRepository;
    private DeviceStateRepository deviceStateRepository;
    private MachineAccessPolicy machineAccessPolicy;
    private MachineService service;

    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        deviceRepository = mock(DeviceRepository.class);
        deviceStateRepository = mock(DeviceStateRepository.class);
        machineAccessPolicy = mock(MachineAccessPolicy.class);
        service = new MachineService(
                mock(MachineRepository.class),
                deviceRepository,
                deviceStateRepository,
                mock(CustomerRepository.class),
                mock(MachineAssignmentRepository.class),
                mock(OwnerContextService.class),
                mock(TenantGuard.class),
                machineAccessPolicy,
                mock(AlertRuleRepository.class),
                mock(SimValidityService.class),
                mock(MachineRegistrationRequestRepository.class));

        Machine machine = new Machine();
        machine.setId(machineId);
        when(machineAccessPolicy.loadAndValidate(machineId)).thenReturn(machine);

        Device device = new Device();
        device.setId(deviceId);
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.of(device));
    }

    @Test
    @DisplayName("snapshot carries input states when a device_states row exists")
    void snapshot_carriesInputStates() {
        DeviceState state = new DeviceState();
        state.setDeviceId(deviceId);
        state.setInputChargingState("ON");
        state.setFenceFaultActive(true);
        when(deviceStateRepository.findById(deviceId)).thenReturn(Optional.of(state));

        TelemetryLatestDto dto = service.getLatestTelemetry(machineId);

        assertEquals("ON", dto.getInputChargingState());
        assertEquals(Boolean.TRUE, dto.getFenceFaultActive());
    }

    @Test
    @DisplayName("missing device_states row yields null input fields, never an error (LEFT JOIN semantics)")
    void missingRow_nullFields() {
        when(deviceStateRepository.findById(deviceId)).thenReturn(Optional.empty());

        TelemetryLatestDto dto = service.getLatestTelemetry(machineId);

        assertNull(dto.getInputChargingState());
        assertNull(dto.getFenceFaultActive());
    }
}

package com.yantrago.api.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.messaging.simp.SimpMessagingTemplate;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class MachineStatusSnapshotTest {
    @Mock MachineAccessPolicy access;
    @Mock DeviceRepository devices;
    @InjectMocks MachineService service;
    private final UUID machineId = UUID.randomUUID();
    private final UUID org = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();

    private Device binding(UUID deviceOrg) {
        Machine machine = new Machine();
        machine.setOrganizationId(org);
        when(access.loadAndValidate(machineId)).thenReturn(machine);
        var device = mock(Device.class);
        when(device.getOrganizationId()).thenReturn(deviceOrg);
        when(devices.findByMachineId(machineId)).thenReturn(Optional.of(device));
        return device;
    }

    @Test
    void restAndPartialStompUseIdenticalSnapshotWithoutMeasurementTimestamp() {
        var device = binding(org);
        when(device.getId()).thenReturn(deviceId);
        when(device.isStatusServerOwned()).thenReturn(true);
        when(device.getStatusFault()).thenReturn("UNKNOWN");
        when(device.getStatusCharging()).thenReturn("ON");
        when(device.getStatusRulesVersion()).thenReturn(5L);
        when(device.getStatusRevision()).thenReturn(42L);
        var now = Instant.now();
        when(device.getStatusEvaluatedAt()).thenReturn(now);
        when(device.getStatusNextExpiry()).thenReturn(now.plusSeconds(900));
        var dto = service.getLatestTelemetry(machineId);
        var messages = mock(SimpMessagingTemplate.class);
        new TelemetryBroadcastService(messages).broadcastStatus(machineId, deviceId, dto.getMachineStatus());
        var sent = ArgumentCaptor.forClass(Object.class);
        verify(messages).convertAndSend(eq("/topic/telemetry/" + machineId), sent.capture());
        var mapper = new ObjectMapper();
        JsonNode frame = mapper.valueToTree(sent.getValue());
        JsonNode rest = mapper.valueToTree(dto);
        assertEquals(rest.required("machineStatus"), frame.required("machineStatus"));
        assertEquals(rest.required("deviceId"), frame.required("deviceId"));
        assertEquals("UNKNOWN", frame.at("/machineStatus/fenceFault").textValue());
        assertEquals("ON", frame.at("/machineStatus/charging").textValue());
        assertEquals(42L, frame.at("/machineStatus/revision").longValue());
        long remaining = frame.at("/machineStatus/validForMs").longValue();
        assertTrue(remaining > 890_000 && remaining <= 900_000);
        assertEquals(3, frame.size());
    }

    @Test
    void legacyExpiredBatteryCannotBeRefreshedByUnrelatedTelemetry() {
        var device = binding(org);
        when(device.getBatteryPct()).thenReturn(0d);
        when(device.getBatteryObservedAt()).thenReturn(Instant.now().minusSeconds(901));
        var result = service.getLatestTelemetry(machineId);
        assertEquals(0d, result.getBatteryPct());
        assertEquals("UNKNOWN", result.getMachineStatus().fenceFault().name());
        assertEquals("UNKNOWN", result.getMachineStatus().charging().name());
    }

    @Test
    void crossTenantDeviceDoesNotLeakTelemetry() {
        binding(UUID.randomUUID());
        assertNull(service.getLatestTelemetry(machineId).getMachineStatus());
    }

    @Test
    void deniedMachineIsNotQueried() {
        when(access.loadAndValidate(machineId)).thenThrow(new SecurityException());
        assertThrows(SecurityException.class, () -> service.getLatestTelemetry(machineId));
        verifyNoInteractions(devices);
    }
    @Test
    void restExposesIndependentObservationTimes() {
        var device = binding(org);
        var batteryAt = Instant.parse("2026-12-22T12:00:00Z");
        var voltageAt = Instant.parse("2026-12-22T12:01:00Z");
        when(device.getBatteryObservedAt()).thenReturn(batteryAt);
        when(device.getVoltageObservedAt()).thenReturn(voltageAt);
        var mapper = new ObjectMapper().findAndRegisterModules()
                .disable(com.fasterxml.jackson.databind.SerializationFeature.WRITE_DATES_AS_TIMESTAMPS);
        var json = mapper.valueToTree(service.getLatestTelemetry(machineId));
        assertEquals("2026-12-22T12:00:00Z", json.required("batteryObservedAt").textValue());
        assertEquals("2026-12-22T12:01:00Z", json.required("voltageObservedAt").textValue());
        assertTrue(json.has("chargingObservedAt"));
        assertTrue(json.has("gsmObservedAt"));
    }

}

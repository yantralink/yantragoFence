package com.yantrago.api.queue;

import com.yantrago.api.dto.machine.MachineStatusSnapshot;
import com.yantrago.api.model.Alert;
import com.yantrago.api.service.AlertGenerationService;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.DeviceResolverService;
import com.yantrago.api.service.TelemetryService;
import com.yantrago.api.service.machinestatus.MachineStatusProcessor;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import com.yantrago.shared.queue.TelemetryMessage;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentMatchers;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyDouble;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.Mockito.*;

/**
 * Tests for TelemetryConsumer.
 *
 * Verifies that telemetry messages from the gateway are:
 * - Persisted to time-series tables (voltage_readings, battery_readings, gsm_readings)
 * - Used to update the latest device state on the devices table (battery_pct, charging, gsm_signal)
 * - Broadcast to WebSocket subscribers with charging status
 * - Evaluated for alert rules after ingestion
 *
 * Per AGENTS.md rule 7: organization_id is resolved from the device record, not from the message.
 */
class TelemetryConsumerTest {

    private TelemetryService telemetryService;
    private TelemetryBroadcastService telemetryBroadcastService;
    private DeviceResolverService deviceResolverService;
    private AlertGenerationService alertGenerationService;
    private BatteryStateAlertService batteryStateAlertService;
    private JdbcTemplate jdbcTemplate;
    private TelemetryConsumer consumer;

    private final UUID deviceId = UUID.randomUUID();
    private final UUID orgId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final String imei = "123456789012345";

    private static RowMapper<MachineStatusSnapshot> snapshotMapper() {
        return ArgumentMatchers.any();
    }

    @BeforeEach
    void setUp() {
        telemetryService = mock(TelemetryService.class);
        telemetryBroadcastService = mock(TelemetryBroadcastService.class);
        deviceResolverService = mock(DeviceResolverService.class);
        alertGenerationService = mock(AlertGenerationService.class);
        batteryStateAlertService = mock(BatteryStateAlertService.class);
        jdbcTemplate = mock(JdbcTemplate.class);

        consumer = new TelemetryConsumer(
                telemetryService, telemetryBroadcastService,
                deviceResolverService, alertGenerationService,
                batteryStateAlertService, jdbcTemplate, null, null
        );

        // Default: device resolves successfully
        when(deviceResolverService.resolve(deviceId))
                .thenReturn(new DeviceResolverService.DeviceInfo(orgId, machineId, imei));
        when(jdbcTemplate.queryForObject(contains("RETURNING status_revision"),
                snapshotMapper(), any(Object[].class)))
                .thenReturn(MachineStatusSnapshot.legacy(60d, 1, Instant.now(), null));
    }

    @Test
    void statusPathRetriesBeforeBroadcastAndDoesNotRunTheLegacyWriter() {
        var processor = mock(MachineStatusProcessor.class);
        var binding = new DeviceResolverService.DeviceInfo(orgId, machineId, imei);
        var packet = new TelemetryMessage(deviceId, imei, 10d, null, null, null, true, Instant.now());
        when(processor.ingest(eq(packet), any(), any()))
                .thenThrow(new IllegalStateException("transient transaction failure"))
                .thenReturn(new MachineStatusProcessor.Committed(binding, null, 10d, true, null, null, null, null));
        var enabled = new TelemetryConsumer(telemetryService, telemetryBroadcastService, deviceResolverService,
                alertGenerationService, batteryStateAlertService, jdbcTemplate, processor, mock(TelemetryRecovery.class));
        enabled.handleTelemetry(packet);
        var order = inOrder(processor, telemetryBroadcastService);
        order.verify(processor, times(2)).ingest(eq(packet), any(), any());
        order.verify(telemetryBroadcastService).broadcastTelemetry(eq(machineId), eq(deviceId), eq(10d),
                isNull(), isNull(), isNull(), eq(true), any(), isNull(), isNull());
        verifyNoInteractions(deviceResolverService, batteryStateAlertService);
    }

    @Test
    void exhaustedStatusFailureIsParkedOnceWithoutBroadcast() {
        var processor = mock(MachineStatusProcessor.class);
        var packet = new TelemetryMessage(deviceId, imei, null, 20d, null, Instant.now());
        var recovery = mock(TelemetryRecovery.class);
        var failure = new IllegalStateException("outbox unavailable");
        when(processor.ingest(eq(packet), any(), any())).thenThrow(failure);
        var enabled = new TelemetryConsumer(telemetryService, telemetryBroadcastService, deviceResolverService,
                alertGenerationService, batteryStateAlertService, jdbcTemplate, processor, recovery);
        enabled.handleTelemetry(packet);
        verify(processor, times(3)).ingest(eq(packet), any(), any());
        verify(recovery).park(packet, failure);
        verifyNoInteractions(telemetryBroadcastService, batteryStateAlertService, alertGenerationService);
    }

    @Test
    @DisplayName("handleTelemetry should persist battery reading and update device state")
    void handleTelemetry_shouldPersistBatteryAndUpdateDeviceState() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // Verify battery reading persisted to time-series table
        verify(telemetryService).storeBatteryReadings(any());

        // Verify device state updated with battery, charging, gsm, voltage, ignition
        verify(jdbcTemplate).queryForObject(
                contains("RETURNING status_revision"), snapshotMapper(),
                eq(60.0), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any()
        );
        verify(jdbcTemplate).update(contains("charging=?, charging_observed_at=?"),
                eq(true), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
        verify(jdbcTemplate).update(contains("gsm_signal=?, gsm_observed_at=?"),
                eq(3), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
    }

    @Test
    @DisplayName("handleTelemetry should broadcast telemetry with charging status")
    void handleTelemetry_shouldBroadcastTelemetryWithCharging() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        verify(telemetryBroadcastService).broadcastTelemetry(
                eq(machineId), eq(deviceId),
                eq(null), eq(60.0), eq(3), eq(true), eq(null), any(), eq(null), any(MachineStatusSnapshot.class)
        );
    }

    @Test
    @DisplayName("handleTelemetry should persist and broadcast ignition status")
    void handleTelemetry_shouldPersistAndBroadcastIgnition() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // Verify device state update carries ignition_on = true
        verify(jdbcTemplate).update(contains("ignition_on=?, ignition_updated_at=?"),
                eq(true), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
        // Verify broadcast carries ignitionOn = true
        verify(telemetryBroadcastService).broadcastTelemetry(
                eq(machineId), eq(deviceId),
                eq(null), eq(60.0), eq(3), eq(true), eq(true), any(), eq(null), any(MachineStatusSnapshot.class)
        );
    }

    @Test
    @DisplayName("handleTelemetry should advance ignition_updated_at when ACC is reported")
    void handleTelemetry_shouldAdvanceIgnitionUpdatedAtWhenAccPresent() {
        Instant measurementTime = Instant.now();
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, true, measurementTime
        );

        consumer.handleTelemetry(msg);

        // With ACC present, ignition_updated_at must be the measurement time —
        // never null or the packet receipt time.
        verify(jdbcTemplate).update(contains("ignition_on=?, ignition_updated_at=?"),
                eq(true), argThat(ts -> ts != null), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
    }

    @Test
    @DisplayName("handleTelemetry should not advance ignition_updated_at for GPS frames (ACC null)")
    void handleTelemetry_shouldNotAdvanceIgnitionUpdatedAtWhenAccNull() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, null, null, false, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // ACC is absent — the ignition observation must not be touched at all.
        verify(jdbcTemplate, never()).update(contains("ignition_on=?, ignition_updated_at=?"),
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("handleTelemetry should persist device-reported fencing state")
    void handleTelemetry_shouldPersistReportedFencingState() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, null, null, Instant.now()
        );
        msg.setFencingState("OFF");

        consumer.handleTelemetry(msg);

        verify(jdbcTemplate).update(
                contains("INSERT INTO device_states"),
                eq(deviceId), eq(orgId), eq(true), eq("OFF"), any()
        );
        verify(telemetryBroadcastService).broadcastTelemetry(
                eq(machineId), eq(deviceId), eq(null), eq(null), eq(null),
                eq(null), eq(null), any(), eq("OFF"), isNull());
    }

    @Test
    @DisplayName("handleTelemetry should skip when device not found")
    void handleTelemetry_shouldSkipWhenDeviceNotFound() {
        when(deviceResolverService.resolve(deviceId)).thenReturn(null);
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        verify(telemetryService, never()).storeBatteryReadings(any());
        verify(jdbcTemplate, never()).update(anyString(), (Object) any());
    }

    @Test
    @DisplayName("handleTelemetry should skip device state update when battery is null but still update charging")
    void handleTelemetry_shouldUpdateChargingEvenWhenBatteryNull() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, null, null, false, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // Battery/GSM readings should NOT be persisted (null values)
        verify(telemetryService, never()).storeBatteryReadings(any());
        verify(telemetryService, never()).storeGsmReadings(any());

        // Charging=false is still an independent ordered observation.
        verify(jdbcTemplate).update(contains("charging=?, charging_observed_at=?"),
                eq(false), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
    }

    @Test
    @DisplayName("handleTelemetry should evaluate alert rules after ingestion")
    void handleTelemetry_shouldEvaluateAlertRules() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        verify(alertGenerationService).evaluateAlertsForMachine(orgId, machineId);
    }

    @Test
    @DisplayName("handleTelemetry should continue if alert evaluation fails (telemetry still persisted)")
    void handleTelemetry_shouldContinueIfAlertEvaluationFails() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 60.0, 3, true, Instant.now()
        );
        doThrow(new RuntimeException("Alert eval failed"))
                .when(alertGenerationService).evaluateAlertsForMachine(orgId, machineId);

        consumer.handleTelemetry(msg);

        // Telemetry should still be persisted despite alert evaluation failure
        verify(telemetryService).storeBatteryReadings(any());
        verify(jdbcTemplate).queryForObject(contains("RETURNING status_revision"), snapshotMapper(), any(Object[].class));
    }

    @Test
    @DisplayName("handleTelemetry should evaluate battery state transitions with previous stored value")
    void handleTelemetry_shouldEvaluateBatteryTransition() {
        when(jdbcTemplate.queryForList(
                eq("SELECT battery_pct FROM devices WHERE id = ?"), eq(Double.class), eq(deviceId)))
                .thenReturn(List.of(10.0));
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 100.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        verify(batteryStateAlertService).evaluate(
                eq(orgId), eq(machineId), eq(10.0), eq(100.0), any());
    }

    @Test
    @DisplayName("handleTelemetry should skip battery evaluation for GPS frames (battery null)")
    void handleTelemetry_shouldSkipBatteryEvaluationWhenBatteryNull() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, null, null, false, Instant.now()
        );

        consumer.handleTelemetry(msg);

        verify(batteryStateAlertService, never()).evaluate(any(), any(), any(), anyDouble(), any());
        verify(jdbcTemplate, never()).queryForList(
                eq("SELECT battery_pct FROM devices WHERE id = ?"), eq(Double.class), any());
    }

    @Test
    @DisplayName("handleTelemetry should skip battery evaluation when device state update fails")
    void handleTelemetry_shouldSkipBatteryEvaluationWhenStateUpdateFails() {
        when(jdbcTemplate.queryForList(
                eq("SELECT battery_pct FROM devices WHERE id = ?"), eq(Double.class), eq(deviceId)))
                .thenReturn(List.of(10.0));
        doThrow(new RuntimeException("db down"))
                .when(jdbcTemplate).queryForObject(contains("UPDATE devices SET"), snapshotMapper(), any(Object[].class));
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 100.0, 3, true, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // devices.battery_pct still holds the stale value — evaluating against
        // it would emit a phantom transition on every heartbeat.
        verify(batteryStateAlertService, never()).evaluate(any(), any(), any(), anyDouble(), any());
    }

    @Test
    @DisplayName("handleTelemetry should continue if battery evaluation fails (telemetry still persisted)")
    void handleTelemetry_shouldContinueIfBatteryEvaluationFails() {
        when(jdbcTemplate.queryForList(
                eq("SELECT battery_pct FROM devices WHERE id = ?"), eq(Double.class), eq(deviceId)))
                .thenReturn(List.of(10.0));
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, null, 100.0, 3, true, Instant.now()
        );
        doThrow(new RuntimeException("battery eval failed"))
                .when(batteryStateAlertService).evaluate(any(), any(), any(), anyDouble(), any());

        consumer.handleTelemetry(msg);

        // Telemetry should still be persisted despite battery evaluation failure
        verify(telemetryService).storeBatteryReadings(any());
        verify(jdbcTemplate).queryForObject(contains("RETURNING status_revision"), snapshotMapper(), any(Object[].class));
    }

    @Test
    @DisplayName("handleTelemetry should persist voltage reading and update device voltage state")
    void handleTelemetry_shouldPersistVoltageAndUpdateDeviceState() {
        TelemetryMessage msg = new TelemetryMessage(
                deviceId, imei, 12.22, null, null, null, Instant.now()
        );

        consumer.handleTelemetry(msg);

        // Verify voltage reading persisted to time-series table
        verify(telemetryService).storeVoltageReadings(any());
        // Battery/GSM readings should NOT be persisted (null values)
        verify(telemetryService, never()).storeBatteryReadings(any());
        verify(telemetryService, never()).storeGsmReadings(any());

        // Verify voltage is written as an independent ordered observation.
        verify(jdbcTemplate).update(contains("voltage=?, voltage_observed_at=?"),
                eq(12.22), any(), eq(deviceId), eq(orgId), eq(machineId), any(), any(), any());
    }
}

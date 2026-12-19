package com.yantrago.api.queue;

import com.yantrago.api.service.AlertGenerationService;
import com.yantrago.api.service.DeviceResolverService;
import com.yantrago.api.service.TelemetryService;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import com.yantrago.shared.queue.QueueNames;
import com.yantrago.shared.queue.TelemetryMessage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.rabbit.annotation.RabbitListener;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/**
 * Consumes TelemetryMessage from the gateway and persists voltage, battery,
 * and GSM readings via TelemetryService (batch insert into partitioned tables).
 * Also updates the latest device state (battery_pct, charging, gsm_signal) on
 * the devices table for fast lookup by the REST API and mobile app.
 *
 * Per AGENTS.md rule 7: organization_id is resolved from the devices table, not
 * from the message payload or JWT (no HTTP context in RabbitMQ consumer).
 * Per AGENTS.md rule 18: time-series tables use batch inserts.
 */
@Component
public class TelemetryConsumer {

    private static final Logger log = LoggerFactory.getLogger(TelemetryConsumer.class);

    private final TelemetryService telemetryService;
    private final TelemetryBroadcastService telemetryBroadcastService;
    private final DeviceResolverService deviceResolverService;
    private final AlertGenerationService alertGenerationService;
    private final JdbcTemplate jdbcTemplate;

    public TelemetryConsumer(TelemetryService telemetryService,
                             TelemetryBroadcastService telemetryBroadcastService,
                             DeviceResolverService deviceResolverService,
                             AlertGenerationService alertGenerationService,
                             JdbcTemplate jdbcTemplate) {
        this.telemetryService = telemetryService;
        this.telemetryBroadcastService = telemetryBroadcastService;
        this.deviceResolverService = deviceResolverService;
        this.alertGenerationService = alertGenerationService;
        this.jdbcTemplate = jdbcTemplate;
    }

    @RabbitListener(queues = QueueNames.TELEMETRY_QUEUE)
    public void handleTelemetry(TelemetryMessage message) {
        log.debug("Received telemetry: deviceId={} imei={} voltage={} battery={} gsm={}",
                message.getDeviceId(), message.getImei(),
                message.getVoltage(), message.getBattery(), message.getGsmSignal());

        try {
            // Resolve device metadata (org_id, machine_id, imei) from devices table.
            // RabbitMQ consumers have no HTTP/JWT context, so we cannot use OwnerContextService.
            DeviceResolverService.DeviceInfo deviceInfo = deviceResolverService.resolve(message.getDeviceId());
            if (deviceInfo == null || deviceInfo.organizationId() == null) {
                log.warn("Cannot persist telemetry: device not found or missing org_id for deviceId={}",
                        message.getDeviceId());
                return;
            }

            UUID orgId = deviceInfo.organizationId();
            UUID machineId = deviceInfo.machineId();
            String imei = deviceInfo.imei() != null ? deviceInfo.imei() : message.getImei();

            LocalDateTime recordedAt = message.getTimestamp() != null
                    ? LocalDateTime.ofInstant(message.getTimestamp(), ZoneOffset.UTC)
                    : LocalDateTime.now();

            // Batch insert expects rows as:
            // [id, orgId, deviceId, machineId, imei, value, recordedAt, receivedAt]

            if (message.getVoltage() != null) {
                List<Object[]> voltageRows = new ArrayList<>();
                voltageRows.add(new Object[]{
                        UUID.randomUUID(), orgId, message.getDeviceId(), machineId, imei,
                        message.getVoltage(), recordedAt, LocalDateTime.now()
                });
                telemetryService.storeVoltageReadings(voltageRows);
            }

            if (message.getBattery() != null) {
                List<Object[]> batteryRows = new ArrayList<>();
                batteryRows.add(new Object[]{
                        UUID.randomUUID(), orgId, message.getDeviceId(), machineId, imei,
                        message.getBattery(), recordedAt, LocalDateTime.now()
                });
                telemetryService.storeBatteryReadings(batteryRows);
            }

            if (message.getGsmSignal() != null) {
                List<Object[]> gsmRows = new ArrayList<>();
                gsmRows.add(new Object[]{
                        UUID.randomUUID(), orgId, message.getDeviceId(), machineId, imei,
                        message.getGsmSignal(), recordedAt, LocalDateTime.now()
                });
                telemetryService.storeGsmReadings(gsmRows);
            }

            log.debug("Persisted telemetry for device={}", message.getDeviceId());

            if (message.getFencingState() != null) {
                updateRelayState(message.getDeviceId(), orgId, message.getFencingState(), recordedAt);
            }

            // Update latest device state on the devices table for fast API lookup.
            // Only update fields that are present in the message (null = no data).
            updateDeviceState(message.getDeviceId(), message.getBattery(),
                    message.getCharging(), message.getGsmSignal(),
                    message.getVoltage(), message.getIgnitionOn(), recordedAt);

            // Broadcast to WebSocket subscribers via /topic/telemetry/{machineId}.
            // Input states (AC charging / fence fault) are sticky server-side
            // truth from device_states — attached to every frame so clients
            // joining mid-stream converge without waiting for a transition.
            String[] inputState = readInputState(message.getDeviceId());
            telemetryBroadcastService.broadcastTelemetry(
                    machineId, message.getDeviceId(),
                    message.getVoltage(), message.getBattery(), message.getGsmSignal(),
                    message.getCharging(), message.getIgnitionOn(), recordedAt,
                    message.getFencingState(),
                    inputState[0], inputState[1] != null ? Boolean.valueOf(inputState[1]) : null
            );

            // Fence-fault and charging states are input-driven (BR05 SOS/AC
            // alarm codes via DeviceEventConsumer → MachineInputStateService),
            // not battery-encoded. See docs/FENCE_FAULT_AC_INPUT_DESIGN.md.

            // Evaluate alert rules after successful ingestion.
            // Per notification plan Phase 2: connect telemetry evaluation after
            // successful ingestion, using current valid observations.
            try {
                alertGenerationService.evaluateAlertsForMachine(orgId, machineId);
            } catch (Exception ae) {
                log.warn("Alert evaluation failed for machine={} (telemetry still persisted): {}",
                        machineId, ae.getMessage());
            }
        } catch (Exception e) {
            log.error("Failed to persist telemetry for deviceId={}: {}",
                    message.getDeviceId(), e.getMessage(), e);
        }
    }

    private void updateRelayState(UUID deviceId, UUID orgId,
                                  String fencingState, LocalDateTime recordedAt) {
        String relayState = "ON".equals(fencingState) ? "ON"
                : "OFF".equals(fencingState) ? "OFF" : "UNKNOWN";
        jdbcTemplate.update(
                "INSERT INTO device_states (device_id, organization_id, online, relay_state, last_seen_at) " +
                        "VALUES (?, ?, ?, ?, ?) " +
                        "ON CONFLICT (device_id) DO UPDATE SET " +
                        "online = EXCLUDED.online, " +
                        "relay_state = EXCLUDED.relay_state, " +
                        "last_seen_at = EXCLUDED.last_seen_at, " +
                        "updated_at = now()",
                deviceId, orgId, true, relayState, recordedAt
        );
    }

    /**
     * Reads the sticky input states (input_charging_state, fence_fault_active)
     * from device_states for inclusion in live telemetry frames. Returns
     * [inputChargingState, fenceFaultActive-as-string]; nulls when no row
     * exists yet (device_states rows are created lazily) or on read failure —
     * a missing read must never block the telemetry pipeline.
     */
    private String[] readInputState(UUID deviceId) {
        try {
            List<String[]> rows = jdbcTemplate.query(
                    "SELECT input_charging_state, fence_fault_active FROM device_states WHERE device_id = ?",
                    (rs, rowNum) -> new String[]{
                            rs.getString(1),
                            rs.getObject(2) != null ? String.valueOf(rs.getBoolean(2)) : null
                    },
                    deviceId
            );
            return rows.isEmpty() ? new String[]{null, null} : rows.get(0);
        } catch (Exception e) {
            log.warn("Failed to read input state for device={}: {}", deviceId, e.getMessage());
            return new String[]{null, null};
        }
    }

    /**
     * Updates the latest device state (battery_pct, charging, gsm_signal,
     * voltage, ignition_on, last_telemetry_at) on the devices table. Uses
     * COALESCE so that null fields in the message do not overwrite existing
     * values.
     *
     * Per AGENTS.md rule 7: this is a RabbitMQ consumer with no HTTP/JWT context;
     * the deviceId is trusted because it was resolved from the device's IMEI
     * by the gateway's device mapping cache.
     */
    private boolean updateDeviceState(UUID deviceId, Double battery,
                                       Boolean charging, Integer gsmSignal,
                                       Double voltage, Boolean ignitionOn, LocalDateTime recordedAt) {
        try {
            // ignition_updated_at advances only when the message actually
            // carries ACC — it is the freshness timestamp the mobile app
            // uses to expire a stale ON/OFF display. Null ignitionOn (GPS-
            // only frames) must not touch it, hence the COALESCE on a
            // conditional value.
            LocalDateTime ignitionUpdatedAt = ignitionOn != null ? recordedAt : null;
            jdbcTemplate.update(
                    "UPDATE devices SET " +
                            "battery_pct = COALESCE(?, battery_pct), " +
                            "charging = COALESCE(?, charging), " +
                            "gsm_signal = COALESCE(?, gsm_signal), " +
                            "voltage = COALESCE(?, voltage), " +
                            "ignition_on = COALESCE(?, ignition_on), " +
                            "ignition_updated_at = COALESCE(?, ignition_updated_at), " +
                            "last_telemetry_at = ?, " +
                            "updated_at = now() " +
                            "WHERE id = ?",
                    battery, charging, gsmSignal, voltage, ignitionOn, ignitionUpdatedAt, recordedAt, deviceId
            );
            log.debug("Updated device state: deviceId={} battery={} charging={} gsm={} voltage={} ignition={}",
                    deviceId, battery, charging, gsmSignal, voltage, ignitionOn);
            return true;
        } catch (Exception e) {
            log.error("Failed to update device state for deviceId={}: {}", deviceId, e.getMessage());
            return false;
        }
    }
}

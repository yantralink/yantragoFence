package com.yantrago.api.queue;

import com.yantrago.api.dto.machine.MachineStatusSnapshot;
import com.yantrago.api.service.AlertGenerationService;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.DeviceResolverService;
import com.yantrago.api.service.TelemetryService;
import com.yantrago.api.service.machinestatus.MachineStatusProcessor;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import com.yantrago.shared.queue.QueueNames;
import com.yantrago.shared.queue.TelemetryMessage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.rabbit.annotation.RabbitListener;
import org.springframework.dao.EmptyResultDataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.lang.Nullable;
import org.springframework.retry.support.RetryTemplate;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.sql.Timestamp;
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
    private final BatteryStateAlertService batteryStateAlertService;
    private final JdbcTemplate jdbcTemplate;
    private final MachineStatusProcessor status;
    private final TelemetryRecovery recovery;
    private final RetryTemplate statusRetry = RetryTemplate.builder().maxAttempts(3)
            .exponentialBackoff(100, 2, 500).build();

    public TelemetryConsumer(TelemetryService telemetryService,
                             TelemetryBroadcastService telemetryBroadcastService,
                             DeviceResolverService deviceResolverService,
                             AlertGenerationService alertGenerationService,
                             BatteryStateAlertService batteryStateAlertService,
                             JdbcTemplate jdbcTemplate, @Nullable MachineStatusProcessor status,
                             @Nullable TelemetryRecovery recovery) {
        this.telemetryService = telemetryService;
        this.telemetryBroadcastService = telemetryBroadcastService;
        this.deviceResolverService = deviceResolverService;
        this.alertGenerationService = alertGenerationService;
        this.batteryStateAlertService = batteryStateAlertService;
        this.jdbcTemplate = jdbcTemplate;
        this.status = status;
        this.recovery = recovery;
        if (status != null && recovery == null) throw new IllegalArgumentException("Telemetry recovery required");
    }

    @RabbitListener(queues = QueueNames.TELEMETRY_QUEUE)
    public void handleTelemetry(TelemetryMessage message) {
        if (status != null) {
            ingestWithStatus(message);
            return;
        }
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

            persistHistory(message, orgId, machineId, imei, recordedAt);

            log.debug("Persisted telemetry for device={}", message.getDeviceId());

            // Read the previous stored battery level before updating device
            // state — it is the previous-state input for transition detection.
            // Skipped entirely for GPS frames (battery == null).
            Double previousBattery = message.getBattery() != null
                    ? readBatteryPct(message.getDeviceId())
                    : null;

            if (message.getFencingState() != null) {
                updateRelayState(message.getDeviceId(), orgId, message.getFencingState(), recordedAt);
            }

            // Update latest device state on the devices table for fast API lookup.
            // Only update fields that are present in the message (null = no data).
            var snapshot = updateDeviceState(message, orgId, machineId, recordedAt);
            boolean rejectedBattery = message.getBattery() != null && snapshot == null;

            // Broadcast to WebSocket subscribers via /topic/telemetry/{machineId}.
            // A rejected delayed battery is omitted so client-side merging keeps
            // the newer stored value; independent fields still follow the legacy contract.
            telemetryBroadcastService.broadcastTelemetry(
                    machineId, message.getDeviceId(),
                    message.getVoltage(), rejectedBattery ? null : message.getBattery(), message.getGsmSignal(),
                    message.getCharging(), message.getIgnitionOn(), recordedAt,
                    message.getFencingState(), snapshot
            );

            // Battery-state transition detection (0/20/40% = fence fault).
            // Notifies only on state transitions — never on repeated values.
            // Skipped when the state update failed: devices.battery_pct would
            // still hold the stale value, so evaluating against it could emit
            // a phantom transition + duplicate push on every heartbeat.
            if (snapshot != null) {
                try {
                    Instant observedAt = message.getTimestamp() != null
                            ? message.getTimestamp()
                            : recordedAt.toInstant(ZoneOffset.UTC);
                    batteryStateAlertService.evaluate(
                            orgId, machineId, previousBattery, message.getBattery(), observedAt);
                } catch (Exception be) {
                    log.warn("Battery state evaluation failed for machine={} (telemetry still persisted): {}",
                            machineId, be.getMessage());
                }
            }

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

    private void ingestWithStatus(TelemetryMessage message) {
        Instant at = message.getTimestamp() == null ? Instant.now() : message.getTimestamp();
        LocalDateTime recorded = LocalDateTime.ofInstant(at, ZoneOffset.UTC);
        // Retry the entire transaction, never just the incident after the baseline has advanced.
        MachineStatusProcessor.Committed result;
        try {
            result = statusRetry.execute(context -> status.ingest(message,
                    binding -> persistHistory(message, binding.organizationId(), binding.machineId(), binding.imei(), recorded),
                    binding -> updateRelayState(message.getDeviceId(), binding.organizationId(),
                            message.getFencingState(), recorded)));
        } catch (RuntimeException failure) {
            recovery.park(message, failure);
            return;
        }
        if (result == null) return;
        UUID machine = result.binding().machineId();
        if (machine == null) return;
        try {
            if (result.battery() == null && result.voltage() == null && result.acc() == null
                    && result.charging() == null && result.gsm() == null && result.relay() == null) {
                telemetryBroadcastService.broadcastStatus(machine, message.getDeviceId(), result.status());
                return;
            }
            telemetryBroadcastService.broadcastTelemetry(machine, message.getDeviceId(), result.voltage(),
                    result.battery(), result.gsm(), result.charging(), result.acc(), recorded, result.relay(), result.status());
        } catch (RuntimeException ex) {
            log.warn("Committed telemetry broadcast failed for machine={}", machine, ex);
        }
        try {
            alertGenerationService.evaluateAlertsForMachine(result.binding().organizationId(), machine);
        } catch (RuntimeException ex) {
            log.warn("Alert evaluation failed for machine={}", machine, ex);
        }
    }

    private void persistHistory(TelemetryMessage message, UUID org, UUID machine, String imei, LocalDateTime at) {
        if (message.getVoltage() != null) {
            telemetryService.storeVoltageReadings(row(message.getDeviceId(), org, machine, imei, message.getVoltage(), at));
        }
        if (message.getBattery() != null) {
            telemetryService.storeBatteryReadings(row(message.getDeviceId(), org, machine, imei, message.getBattery(), at));
        }
        if (message.getGsmSignal() != null) {
            telemetryService.storeGsmReadings(row(message.getDeviceId(), org, machine, imei, message.getGsmSignal(), at));
        }
    }

    private List<Object[]> row(UUID device, UUID org, UUID machine, String imei, Number value, LocalDateTime at) {
        return List.<Object[]>of(new Object[]{UUID.randomUUID(), org, device, machine, imei, value, at,
                LocalDateTime.now(ZoneOffset.UTC)});
    }

    /**
     * Reads the currently stored battery_pct for a device. Returns null when
     * the device has no stored reading yet (first-ever battery observation).
     */
    private Double readBatteryPct(UUID deviceId) {
        List<Double> rows = jdbcTemplate.queryForList(
                "SELECT battery_pct FROM devices WHERE id = ?", Double.class, deviceId);
        return rows.isEmpty() ? null : rows.get(0);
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
     * Updates the latest device state (battery_pct, charging, gsm_signal,
     * voltage, ignition_on, last_telemetry_at) on the devices table. Each
     * observation is ordered independently so a delayed packet cannot replace
     * a newer value for an unrelated input.
     *
     * Per AGENTS.md rule 7: this is a RabbitMQ consumer with no HTTP/JWT context;
     * the deviceId is trusted because it was resolved from the device's IMEI
     * by the gateway's device mapping cache.
     */
    private MachineStatusSnapshot updateDeviceState(TelemetryMessage message, UUID orgId, UUID machineId,
                                                     LocalDateTime recordedAt) {
        Timestamp observed = Timestamp.from(recordedAt.toInstant(ZoneOffset.UTC));
        updateObservation("voltage", "voltage_observed_at", message.getVoltage(), observed,
                message.getDeviceId(), orgId, machineId);
        updateObservation("gsm_signal", "gsm_observed_at", message.getGsmSignal(), observed,
                message.getDeviceId(), orgId, machineId);
        updateObservation("charging", "charging_observed_at", message.getCharging(), observed,
                message.getDeviceId(), orgId, machineId);
        updateObservation("ignition_on", "ignition_updated_at", message.getIgnitionOn(), observed,
                message.getDeviceId(), orgId, machineId);
        jdbcTemplate.update("""
                UPDATE devices SET last_telemetry_at=?, updated_at=now()
                WHERE id=? AND organization_id=? AND machine_id IS NOT DISTINCT FROM ?
                  AND (last_telemetry_at IS NULL OR ? > last_telemetry_at)
                  AND (status_bound_at IS NULL OR ? >= status_bound_at)
                  AND ? <= now() + interval '30 seconds'
                """, observed, message.getDeviceId(), orgId, machineId, observed, observed, observed);
        if (message.getBattery() == null) return null;
        // Return the exact committed revision without a second, racing SELECT. An older,
        // pre-binding or future-skewed battery report must not claim a newer revision.
        try {
            return jdbcTemplate.queryForObject("""
                    UPDATE devices SET battery_pct=?, battery_observed_at=?,
                      status_revision=status_revision+1, status_server_owned=false, updated_at=now()
                    WHERE id=? AND organization_id=? AND machine_id IS NOT DISTINCT FROM ?
                      AND (battery_observed_at IS NULL OR ? > battery_observed_at)
                      AND (status_bound_at IS NULL OR ? >= status_bound_at)
                      AND ? <= now() + interval '30 seconds'
                    RETURNING status_revision,battery_observed_at,status_bound_at
                    """, (rs, row) -> {
                Timestamp bound = rs.getTimestamp("status_bound_at");
                return MachineStatusSnapshot.legacy(message.getBattery(), rs.getLong("status_revision"),
                        rs.getTimestamp("battery_observed_at").toInstant(), bound == null ? null : bound.toInstant());
            }, message.getBattery(), observed, message.getDeviceId(), orgId, machineId,
                    observed, observed, observed);
        } catch (EmptyResultDataAccessException rejected) {
            return null;
        }
    }

    private void updateObservation(String column, String observedColumn, Object value, Timestamp observed,
                                   UUID deviceId, UUID orgId, UUID machineId) {
        if (value == null) return;
        jdbcTemplate.update("UPDATE devices SET " + column + "=?, " + observedColumn + "=?, updated_at=now() " +
                "WHERE id=? AND organization_id=? AND machine_id IS NOT DISTINCT FROM ? " +
                "AND (" + observedColumn + " IS NULL OR ? > " + observedColumn + ") " +
                "AND (status_bound_at IS NULL OR ? >= status_bound_at) " +
                "AND ? <= now() + interval '30 seconds'",
                value, observed, deviceId, orgId, machineId, observed, observed, observed);
    }
}

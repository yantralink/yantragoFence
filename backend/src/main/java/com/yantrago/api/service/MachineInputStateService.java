package com.yantrago.api.service;

import com.yantrago.api.model.Alert;
import com.yantrago.api.repository.AlertRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

/**
 * Input-driven machine state machines (design: docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
 *
 * Owns the two BR05 hardware-input state machines:
 *
 *   AC detection input (0x4C = on / 0x4D = off) — edge-pair machine driving
 *   the charging bulb. State persists in device_states.input_charging_state.
 *
 *   SOS input (0x01) — pulse-timeout machine driving the fence-fault bulb.
 *   The machine's fault line re-triggers the SOS input every ~4–5 s while a
 *   fault exists (production-verified). The first pulse of an episode opens
 *   exactly one FENCE_FAULT incident (one notification); subsequent pulses
 *   only refresh Redis. Silence longer than fence-fault.pulse-clear-timeout-seconds
 *   closes the episode — handled by FenceFaultTimeoutSweeper.
 *
 * Scale rule (§7A of the design): high-frequency work in Redis, never in
 * Postgres. Per pulse there is exactly ONE Redis write and zero DB writes.
 * Postgres is written on episode boundaries only.
 *
 * Redis keys per machine:
 *   fence:pulse:{machineId}  — "{epochSecond}:{count}", refreshed per pulse (TTL)
 *   fence:active:{machineId} — episode-active marker, present while the incident
 *                              is open; deleted by the sweeper at close
 *
 * Per AGENTS.md rule 4: invoked only from the RabbitMQ path (DeviceEventConsumer).
 * Per AGENTS.md rule 7: org/machine/device ids are resolved upstream from the
 * device record, never from the message payload.
 */
@Service
public class MachineInputStateService {

    private static final Logger log = LoggerFactory.getLogger(MachineInputStateService.class);

    public static final int ALARM_SOS = 0x01;
    public static final int ALARM_AC_ON = 0x4C;
    public static final int ALARM_AC_OFF = 0x4D;

    public static final String ALERT_TYPE_FAULT = "FENCE_FAULT";

    /** device_alarm_events.event_meaning values. */
    public static final String EVENT_FAULT_START = "FAULT_EPISODE_START";
    public static final String EVENT_FAULT_END = "FAULT_EPISODE_END";
    public static final String EVENT_CHARGING_ON = "CHARGING_ON";
    public static final String EVENT_CHARGING_OFF = "CHARGING_OFF";
    public static final String EVENT_UNMAPPED = "UNMAPPED_ALARM";

    /** Throttle window for UNMAPPED_ALARM rows — one row per (device, code) per window. */
    private static final long UNMAPPED_LOG_THROTTLE_SECONDS = 300;

    private final StringRedisTemplate redisTemplate;
    private final JdbcTemplate jdbcTemplate;
    private final AlertRepository alertRepository;
    private final CanonicalAlertService canonicalAlertService;
    private final com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService;
    private final long pulseKeyTtlSeconds;

    public MachineInputStateService(StringRedisTemplate redisTemplate,
                                    JdbcTemplate jdbcTemplate,
                                    AlertRepository alertRepository,
                                    CanonicalAlertService canonicalAlertService,
                                    com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService,
                                    @Value("${fence-fault.pulse-key-ttl-seconds:120}") long pulseKeyTtlSeconds) {
        this.redisTemplate = redisTemplate;
        this.jdbcTemplate = jdbcTemplate;
        this.alertRepository = alertRepository;
        this.canonicalAlertService = canonicalAlertService;
        this.telemetryBroadcastService = telemetryBroadcastService;
        this.pulseKeyTtlSeconds = pulseKeyTtlSeconds;
    }

    static String pulseKey(UUID machineId) {
        return "fence:pulse:" + machineId;
    }

    static String activeKey(UUID machineId) {
        return "fence:active:" + machineId;
    }

    /**
     * Routes one input alarm. Returns true when the code was handled here,
     * false when the caller should continue its own unmapped-code path.
     */
    public boolean handleInputAlarm(int alarmCode, UUID orgId, UUID machineId, UUID deviceId,
                                    String imei, Instant occurredAt) {
        if (orgId == null || machineId == null) {
            log.debug("Skipping input alarm 0x{} — device not bound to a machine (deviceId={})",
                    String.format("%02X", alarmCode), deviceId);
            return true;
        }
        Instant ts = occurredAt != null ? occurredAt : Instant.now();
        switch (alarmCode) {
            case ALARM_AC_ON -> {
                onAcEdge(true, orgId, machineId, deviceId, imei, ts);
                return true;
            }
            case ALARM_AC_OFF -> {
                onAcEdge(false, orgId, machineId, deviceId, imei, ts);
                return true;
            }
            case ALARM_SOS -> {
                onPulse(orgId, machineId, deviceId, imei, ts);
                return true;
            }
            default -> {
                return false;
            }
        }
    }

    // ===== AC input — charging state machine =====

    private void onAcEdge(boolean on, UUID orgId, UUID machineId, UUID deviceId,
                          String imei, Instant occurredAt) {
        String newState = on ? "ON" : "OFF";
        try {
            String current = readInputChargingState(deviceId);
            if (newState.equals(current)) {
                // Devices may re-emit the current state (e.g. right after login).
                // Not a transition — no event row, no timestamp churn.
                log.debug("AC edge 0x{} for machine={} duplicates current state {} — ignored",
                        String.format("%02X", on ? ALARM_AC_ON : ALARM_AC_OFF), machineId, newState);
                return;
            }

            jdbcTemplate.update(
                    "INSERT INTO device_states (device_id, organization_id, online, relay_state, " +
                            "input_charging_state, input_charging_updated_at, updated_at) " +
                            "VALUES (?, ?, FALSE, 'UNKNOWN', ?, ?, now()) " +
                            "ON CONFLICT (device_id) DO UPDATE SET " +
                            "input_charging_state = EXCLUDED.input_charging_state, " +
                            "input_charging_updated_at = EXCLUDED.input_charging_updated_at, " +
                            "updated_at = now()",
                    deviceId, orgId, newState, java.sql.Timestamp.from(occurredAt));

            insertAlarmEvent(orgId, deviceId, machineId, imei,
                    on ? ALARM_AC_ON : ALARM_AC_OFF,
                    on ? EVENT_CHARGING_ON : EVENT_CHARGING_OFF, occurredAt);

            // Broadcast after the DB write so a client reading REST in
            // response to this frame sees the committed state.
            telemetryBroadcastService.broadcastInputState(machineId, deviceId, newState, null);

            log.info("Charging state transition for machine={}: {} -> {} (AC edge)",
                    machineId, current, newState);
        } catch (Exception e) {
            log.error("Failed to process AC edge on={} for machine={}: {}", on, machineId, e.getMessage(), e);
        }
    }

    private String readInputChargingState(UUID deviceId) {
        List<String> rows = jdbcTemplate.queryForList(
                "SELECT input_charging_state FROM device_states WHERE device_id = ?",
                String.class, deviceId);
        return rows.isEmpty() ? null : rows.get(0);
    }

    // ===== SOS input — fence-fault pulse machine =====

    private void onPulse(UUID orgId, UUID machineId, UUID deviceId, String imei, Instant occurredAt) {
        try {
            refreshPulseKey(machineId, occurredAt);

            if (Boolean.TRUE.equals(redisTemplate.hasKey(activeKey(machineId)))) {
                // Episode already open — the entire per-pulse cost was the
                // single Redis write above. No DB work, ever.
                log.debug("Fence-fault pulse for machine={} (episode active)", machineId);
                return;
            }

            // No active marker. Normally this is the first pulse of a new
            // episode. After Redis data loss the incident may already be open
            // in Postgres — detect that and re-arm the marker silently instead
            // of producing a duplicate notification.
            Alert open = alertRepository.findOpenIncident(orgId, machineId, ALERT_TYPE_FAULT).orElse(null);
            if (open != null) {
                armActiveMarker(machineId);
                markFaultActive(deviceId, orgId);
                telemetryBroadcastService.broadcastInputState(machineId, deviceId, null, true);
                log.info("Re-armed fence-fault marker for machine={} — incident {} already open",
                        machineId, open.getId());
                return;
            }

            canonicalAlertService.processAlertEvent(
                    machineId, ALERT_TYPE_FAULT, "WARNING",
                    "Fence fault detected",
                    occurredAt, null, null, null);

            armActiveMarker(machineId);
            markFaultActive(deviceId, orgId);
            insertAlarmEvent(orgId, deviceId, machineId, imei, ALARM_SOS, EVENT_FAULT_START, occurredAt);
            telemetryBroadcastService.broadcastInputState(machineId, deviceId, null, true);
            log.info("Fence fault episode opened for machine={} (first SOS pulse)", machineId);
        } catch (Exception e) {
            log.error("Failed to process fence-fault pulse for machine={}: {}", machineId, e.getMessage(), e);
        }
    }

    /**
     * Read-modify-write of the pulse key "{epochSecond}:{count}". Concurrent
     * pulses for the same machine can lose one count increment — accepted:
     * the count is a duration diagnostic, not an exact measurement.
     */
    private void refreshPulseKey(UUID machineId, Instant occurredAt) {
        String key = pulseKey(machineId);
        int count = 0;
        String existing = redisTemplate.opsForValue().get(key);
        if (existing != null) {
            int sep = existing.indexOf(':');
            if (sep > 0) {
                try {
                    count = Integer.parseInt(existing.substring(sep + 1));
                } catch (NumberFormatException ignored) {
                    // corrupt value — restart the count
                }
            }
        }
        redisTemplate.opsForValue().set(key, occurredAt.getEpochSecond() + ":" + (count + 1),
                pulseKeyTtlSeconds, TimeUnit.SECONDS);
    }

    private void armActiveMarker(UUID machineId) {
        // No expiry of its own — the sweeper owns deletion at episode close.
        // The 24 h TTL is purely a safety net against a permanently stuck key.
        redisTemplate.opsForValue().set(activeKey(machineId), "1", 24, TimeUnit.HOURS);
    }

    private void markFaultActive(UUID deviceId, UUID orgId) {
        jdbcTemplate.update(
                "INSERT INTO device_states (device_id, organization_id, online, relay_state, " +
                        "fence_fault_active, fence_fault_since, updated_at) " +
                        "VALUES (?, ?, FALSE, 'UNKNOWN', TRUE, now(), now()) " +
                        "ON CONFLICT (device_id) DO UPDATE SET " +
                        "fence_fault_active = TRUE, fence_fault_since = now(), updated_at = now()",
                deviceId, orgId);
    }

    // ===== Unmapped alarm audit =====

    /**
     * Writes an UNMAPPED_ALARM audit row for alarm codes nobody handles,
     * throttled to one row per (device, code) per 5 minutes — vibration
     * bursts must not flood the table.
     */
    public void logUnmappedAlarm(int alarmCode, UUID orgId, UUID machineId, UUID deviceId,
                                 String imei, Instant occurredAt) {
        if (orgId == null || deviceId == null) {
            return;
        }
        Instant ts = occurredAt != null ? occurredAt : Instant.now();
        try {
            Integer recent = jdbcTemplate.queryForObject(
                    "SELECT count(*) FROM device_alarm_events WHERE device_id = ? AND alarm_code = ? " +
                            "AND event_meaning = ? AND occurred_at > ?",
                    Integer.class, deviceId, alarmCode, EVENT_UNMAPPED,
                    java.sql.Timestamp.from(ts.minusSeconds(UNMAPPED_LOG_THROTTLE_SECONDS)));
            if (recent != null && recent > 0) {
                return;
            }
            insertAlarmEvent(orgId, deviceId, machineId, imei, alarmCode, EVENT_UNMAPPED, ts);
        } catch (Exception e) {
            log.warn("Failed to log unmapped alarm 0x{} for deviceId={}: {}",
                    String.format("%02X", alarmCode), deviceId, e.getMessage());
        }
    }

    // ===== Shared =====

    private void insertAlarmEvent(UUID orgId, UUID deviceId, UUID machineId, String imei,
                                  int alarmCode, String meaning, Instant occurredAt) {
        jdbcTemplate.update(
                "INSERT INTO device_alarm_events (id, organization_id, device_id, machine_id, imei, " +
                        "alarm_code, event_meaning, occurred_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                UUID.randomUUID(), orgId, deviceId, machineId, imei != null ? imei : "",
                alarmCode, meaning, java.sql.Timestamp.from(occurredAt));
    }
}

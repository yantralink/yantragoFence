package com.yantrago.api.service;

import com.yantrago.api.model.Alert;
import com.yantrago.api.repository.AlertRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.UUID;

/**
 * Closes fence-fault episodes whose SOS pulse stream has gone silent
 * (design: docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
 *
 * While a fault exists the machine re-triggers the SOS input every ~4–5 s;
 * each pulse refreshes the Redis pulse key. If no pulse arrives for
 * fence-fault.pulse-clear-timeout-seconds (default 35), the fault is over
 * — or at least unobservable, which is operationally the same thing.
 *
 * Per sweep, per open incident:
 *   - read the pulse key (one Redis GET — never a fleet scan);
 *   - on timeout: finalize the incident silently (final pulse count and
 *     last-observed time transferred from Redis — the only DB write of the
 *     episode besides its opening), clear the device_states bulb flag,
 *     delete the Redis keys, write the FAULT_EPISODE_END audit row.
 *
 * Resolution is silent by product decision — users are notified only when a
 * fault is detected, never when it clears.
 *
 * Guard rails (same philosophy as CommandTimeoutScheduler):
 *   - each incident is processed independently — one failure does not stop
 *     the sweep;
 *   - incidents are finalized in small sweeps, so a mass-fault wave closing
 *     at once spreads over a few runs naturally.
 */
@Component
public class FenceFaultTimeoutSweeper {

    private static final Logger log = LoggerFactory.getLogger(FenceFaultTimeoutSweeper.class);

    private final AlertRepository alertRepository;
    private final CanonicalAlertService canonicalAlertService;
    private final StringRedisTemplate redisTemplate;
    private final JdbcTemplate jdbcTemplate;
    private final com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService;
    private final long clearTimeoutSeconds;

    public FenceFaultTimeoutSweeper(AlertRepository alertRepository,
                                    CanonicalAlertService canonicalAlertService,
                                    StringRedisTemplate redisTemplate,
                                    JdbcTemplate jdbcTemplate,
                                    com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService,
                                    @Value("${fence-fault.pulse-clear-timeout-seconds:35}") long clearTimeoutSeconds) {
        this.alertRepository = alertRepository;
        this.canonicalAlertService = canonicalAlertService;
        this.redisTemplate = redisTemplate;
        this.jdbcTemplate = jdbcTemplate;
        this.telemetryBroadcastService = telemetryBroadcastService;
        this.clearTimeoutSeconds = clearTimeoutSeconds;
    }

    @Scheduled(fixedDelayString = "${fence-fault.sweeper-interval-ms:10000}")
    public void closeSilentEpisodes() {
        List<Alert> openIncidents = alertRepository
                .findByAlertTypeAndIncidentState(MachineInputStateService.ALERT_TYPE_FAULT, "OPEN");
        if (openIncidents.isEmpty()) {
            return;
        }

        long nowEpoch = Instant.now().getEpochSecond();
        for (Alert incident : openIncidents) {
            try {
                processIncident(incident, nowEpoch);
            } catch (Exception e) {
                log.error("Fence-fault sweep failed for incident={} machine={}: {}",
                        incident.getId(), incident.getMachineId(), e.getMessage(), e);
            }
        }
    }

    private void processIncident(Alert incident, long nowEpoch) {
        UUID machineId = incident.getMachineId();
        String pulseData;
        try {
            pulseData = redisTemplate.opsForValue().get(MachineInputStateService.pulseKey(machineId));
        } catch (Exception e) {
            // Redis trouble must never resolve incidents — pulses may be flowing fine.
            log.warn("Redis read failed in fence-fault sweep for machine={} — skipping: {}",
                    machineId, e.getMessage());
            return;
        }

        Long lastPulseEpoch = null;
        int pulseCount = 0;
        if (pulseData != null) {
            int sep = pulseData.indexOf(':');
            try {
                lastPulseEpoch = sep > 0
                        ? Long.parseLong(pulseData.substring(0, sep))
                        : Long.parseLong(pulseData);
                if (sep > 0) {
                    pulseCount = Integer.parseInt(pulseData.substring(sep + 1));
                }
            } catch (NumberFormatException e) {
                log.warn("Corrupt pulse key value '{}' for machine={} — treating as missing",
                        pulseData, machineId);
                lastPulseEpoch = null;
            }
        }

        if (lastPulseEpoch == null) {
            // Pulse key missing entirely. If pulses were flowing the key would
            // exist — this is either a genuinely silent episode whose key
            // expired, or Redis data loss. Fall back to the incident's own
            // timestamps so a freshly opened episode is never closed early.
            lastPulseEpoch = incident.getLastObservedAt() != null
                    ? incident.getLastObservedAt().toEpochSecond(ZoneOffset.UTC)
                    : incident.getTriggeredAt().toEpochSecond(ZoneOffset.UTC);
        }

        long silentFor = nowEpoch - lastPulseEpoch;
        if (silentFor < clearTimeoutSeconds) {
            return; // fault still active — pulses flowing
        }

        finalizeEpisode(incident, pulseCount, lastPulseEpoch, silentFor);
    }

    private void finalizeEpisode(Alert incident, int pulseCount, long lastPulseEpoch, long silentFor) {
        UUID orgId = incident.getOrganizationId();
        UUID machineId = incident.getMachineId();

        // +1: the opening pulse itself is included in the Redis count already,
        // but if the count is zero (corrupt/lost data) leave the stored count.
        canonicalAlertService.finalizeIncidentSilently(
                orgId, machineId, MachineInputStateService.ALERT_TYPE_FAULT,
                pulseCount, Instant.ofEpochSecond(lastPulseEpoch),
                "No fault pulse for " + silentFor + " s — cleared");

        clearFaultFlag(machineId);
        redisTemplate.delete(MachineInputStateService.pulseKey(machineId));
        redisTemplate.delete(MachineInputStateService.activeKey(machineId));

        UUID deviceId = resolveDeviceId(machineId);
        if (deviceId != null) {
            // Broadcast after the DB write so a client reading REST in
            // response to this frame sees the committed state.
            telemetryBroadcastService.broadcastInputState(machineId, deviceId, null, false);
        }
        insertEpisodeEndEvent(incident, deviceId, lastPulseEpoch);

        log.info("Fence fault episode closed for machine={} incident={} pulses={} silentFor={}s",
                machineId, incident.getId(), pulseCount, silentFor);
    }

    private void clearFaultFlag(UUID machineId) {
        jdbcTemplate.update(
                "UPDATE device_states SET fence_fault_active = FALSE, fence_fault_since = NULL, updated_at = now() " +
                        "WHERE device_id IN (SELECT id FROM devices WHERE machine_id = ?)",
                machineId);
    }

    private UUID resolveDeviceId(UUID machineId) {
        try {
            List<UUID> deviceRows = jdbcTemplate.queryForList(
                    "SELECT id FROM devices WHERE machine_id = ?", UUID.class, machineId);
            return deviceRows.isEmpty() ? null : deviceRows.get(0);
        } catch (Exception e) {
            log.warn("Failed to resolve device for machine={}: {}", machineId, e.getMessage());
            return null;
        }
    }

    private void insertEpisodeEndEvent(Alert incident, UUID deviceId, long lastPulseEpoch) {
        if (deviceId == null) {
            return;
        }
        try {
            List<String> imeiRows = jdbcTemplate.queryForList(
                    "SELECT imei FROM devices WHERE id = ?", String.class, deviceId);
            jdbcTemplate.update(
                    "INSERT INTO device_alarm_events (id, organization_id, device_id, machine_id, imei, " +
                            "alarm_code, event_meaning, occurred_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    UUID.randomUUID(), incident.getOrganizationId(), deviceId, incident.getMachineId(),
                    imeiRows.isEmpty() ? "" : imeiRows.get(0),
                    MachineInputStateService.ALARM_SOS, MachineInputStateService.EVENT_FAULT_END,
                    java.sql.Timestamp.from(Instant.ofEpochSecond(lastPulseEpoch)));
        } catch (Exception e) {
            // Audit-row failure must not affect the episode close that already happened.
            log.warn("Failed to write FAULT_EPISODE_END for incident={}: {}", incident.getId(), e.getMessage());
        }
    }
}

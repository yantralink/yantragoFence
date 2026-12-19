package com.yantrago.api.service;

import com.yantrago.api.model.Alert;
import com.yantrago.api.repository.AlertRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.jdbc.core.JdbcTemplate;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Tests for MachineInputStateService — the input-driven state machines
 * (docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
 *
 * Scale invariant under test: while a fault episode is active, a pulse costs
 * exactly one Redis write and zero database interactions.
 *
 * jdbcTemplate varargs arity notes (verification shapes must match exactly):
 *   INSERT INTO device_alarm_events  — sql + 8 args
 *   device_states charging upsert    — sql + 4 args
 *   device_states fault-flag upsert  — sql + 2 args
 */
class MachineInputStateServiceTest {

    private StringRedisTemplate redisTemplate;
    private ValueOperations<String, String> valueOps;
    private JdbcTemplate jdbcTemplate;
    private AlertRepository alertRepository;
    private CanonicalAlertService canonicalAlertService;
    private com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService;
    private MachineInputStateService service;

    private final UUID orgId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final String imei = "866221071626621";
    private final Instant now = Instant.now();

    @BeforeEach
    void setUp() {
        redisTemplate = mock(StringRedisTemplate.class);
        valueOps = mock(ValueOperations.class);
        jdbcTemplate = mock(JdbcTemplate.class);
        alertRepository = mock(AlertRepository.class);
        canonicalAlertService = mock(CanonicalAlertService.class);
        telemetryBroadcastService = mock(com.yantrago.api.websocket.TelemetryBroadcastService.class);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        service = new MachineInputStateService(
                redisTemplate, jdbcTemplate, alertRepository, canonicalAlertService,
                telemetryBroadcastService, 120);
    }

    private void verifyEventRowInserted() {
        verify(jdbcTemplate).update(contains("INSERT INTO device_alarm_events"),
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    private void verifyNoEventRowInserted() {
        verify(jdbcTemplate, never()).update(contains("INSERT INTO device_alarm_events"),
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    // ===== SOS pulse machine =====

    @Test
    @DisplayName("first SOS pulse opens one incident, arms marker, sets fault flag, writes episode-start event")
    void firstPulse_opensEpisode() {
        when(redisTemplate.hasKey("fence:active:" + machineId)).thenReturn(false);
        when(alertRepository.findOpenIncident(orgId, machineId, "FENCE_FAULT")).thenReturn(Optional.empty());

        boolean handled = service.handleInputAlarm(
                MachineInputStateService.ALARM_SOS, orgId, machineId, deviceId, imei, now);

        assertTrue(handled);
        // exactly one notification-producing call
        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("FENCE_FAULT"), eq("WARNING"), anyString(), eq(now), isNull(), isNull(), isNull());
        // pulse key refreshed
        verify(valueOps).set(eq("fence:pulse:" + machineId), contains(":"), eq(120L), eq(TimeUnit.SECONDS));
        // active marker armed
        verify(valueOps).set(eq("fence:active:" + machineId), eq("1"), eq(24L), eq(TimeUnit.HOURS));
        // fault flag upsert — sql + deviceId, orgId
        verify(jdbcTemplate).update(contains("fence_fault_active"), eq(deviceId), eq(orgId));
        // episode-start audit row
        verifyEventRowInserted();
        // immediate WebSocket broadcast: fault active
        verify(telemetryBroadcastService).broadcastInputState(machineId, deviceId, null, true);
    }

    @Test
    @DisplayName("repeat pulse during active episode costs one Redis write and zero DB interactions")
    void repeatPulse_noDbWrites() {
        when(valueOps.get("fence:pulse:" + machineId)).thenReturn("1000:7");
        when(redisTemplate.hasKey("fence:active:" + machineId)).thenReturn(true);

        service.handleInputAlarm(MachineInputStateService.ALARM_SOS, orgId, machineId, deviceId, imei, now);

        // count incremented 7 -> 8 in the same key
        verify(valueOps).set(eq("fence:pulse:" + machineId), endsWith(":8"), eq(120L), eq(TimeUnit.SECONDS));
        // zero database work — and no broadcast: bulbs move on transitions only
        verifyNoInteractions(canonicalAlertService);
        verifyNoInteractions(alertRepository);
        verifyNoInteractions(jdbcTemplate);
        verifyNoInteractions(telemetryBroadcastService);
    }

    @Test
    @DisplayName("pulse with missing marker but already-open incident re-arms silently without notification (Redis-loss path)")
    void pulseWithOpenIncident_rearmsSilently() {
        Alert open = new Alert();
        open.setId(UUID.randomUUID());
        when(redisTemplate.hasKey("fence:active:" + machineId)).thenReturn(false);
        when(alertRepository.findOpenIncident(orgId, machineId, "FENCE_FAULT")).thenReturn(Optional.of(open));

        service.handleInputAlarm(MachineInputStateService.ALARM_SOS, orgId, machineId, deviceId, imei, now);

        verify(canonicalAlertService, never()).processAlertEvent(any(), any(), any(), any(), any(), any(), any(), any());
        verify(valueOps).set(eq("fence:active:" + machineId), eq("1"), eq(24L), eq(TimeUnit.HOURS));
        // fault flag re-armed, but no episode-start audit row
        verify(jdbcTemplate).update(contains("fence_fault_active"), eq(deviceId), eq(orgId));
        verifyNoEventRowInserted();
        // clients are still told the fault is active (they may have missed the original broadcast)
        verify(telemetryBroadcastService).broadcastInputState(machineId, deviceId, null, true);
    }

    // ===== AC edge machine =====

    @Test
    @DisplayName("AC ON edge from OFF state transitions, upserts state and writes CHARGING_ON event")
    void acOnEdge_transition() {
        when(jdbcTemplate.queryForList(contains("input_charging_state"), eq(String.class), eq(deviceId)))
                .thenReturn(List.of("OFF"));

        boolean handled = service.handleInputAlarm(
                MachineInputStateService.ALARM_AC_ON, orgId, machineId, deviceId, imei, now);

        assertTrue(handled);
        // upsert — sql + deviceId, orgId, newState, timestamp
        verify(jdbcTemplate).update(contains("input_charging_state"), eq(deviceId), eq(orgId), eq("ON"), any());
        verifyEventRowInserted();
        // immediate WebSocket broadcast: charging ON
        verify(telemetryBroadcastService).broadcastInputState(machineId, deviceId, "ON", null);
    }

    @Test
    @DisplayName("AC ON edge when already ON is a duplicate — no writes at all")
    void acOnEdge_duplicateIgnored() {
        when(jdbcTemplate.queryForList(contains("input_charging_state"), eq(String.class), eq(deviceId)))
                .thenReturn(List.of("ON"));

        service.handleInputAlarm(MachineInputStateService.ALARM_AC_ON, orgId, machineId, deviceId, imei, now);

        verifyNoEventRowInserted();
        verify(jdbcTemplate, never()).update(contains("INSERT INTO device_states"), any(), any(), any(), any());
        // no broadcast for a non-transition
        verifyNoInteractions(telemetryBroadcastService);
    }

    @Test
    @DisplayName("AC OFF edge with no prior row (first ever) is treated as a transition")
    void acOffEdge_firstEver() {
        when(jdbcTemplate.queryForList(contains("input_charging_state"), eq(String.class), eq(deviceId)))
                .thenReturn(List.of());

        service.handleInputAlarm(MachineInputStateService.ALARM_AC_OFF, orgId, machineId, deviceId, imei, now);

        verify(jdbcTemplate).update(contains("input_charging_state"), eq(deviceId), eq(orgId), eq("OFF"), any());
        verifyEventRowInserted();
    }

    // ===== Unmapped alarm audit =====

    @Test
    @DisplayName("unmapped alarm writes audit row when none recent")
    void unmappedAlarm_writtenWhenNotRecent() {
        when(jdbcTemplate.queryForObject(contains("count(*)"), eq(Integer.class),
                any(), any(), any(), any())).thenReturn(0);

        service.logUnmappedAlarm(0x03, orgId, machineId, deviceId, imei, now);

        verifyEventRowInserted();
    }

    @Test
    @DisplayName("unmapped alarm suppressed within the throttle window")
    void unmappedAlarm_throttled() {
        when(jdbcTemplate.queryForObject(contains("count(*)"), eq(Integer.class),
                any(), any(), any(), any())).thenReturn(1);

        service.logUnmappedAlarm(0x03, orgId, machineId, deviceId, imei, now);

        verifyNoEventRowInserted();
    }

    // ===== Guard rails =====

    @Test
    @DisplayName("unbound device (null machine) is skipped without any work")
    void unboundDevice_skipped() {
        service.handleInputAlarm(MachineInputStateService.ALARM_SOS, orgId, null, deviceId, imei, now);

        verifyNoInteractions(canonicalAlertService);
        verify(valueOps, never()).set(anyString(), anyString(), anyLong(), any(TimeUnit.class));
    }

    @Test
    @DisplayName("unknown alarm code returns false so the caller can continue its own mapping path")
    void unknownCode_notHandled() {
        boolean handled = service.handleInputAlarm(0x0E, orgId, machineId, deviceId, imei, now);

        assertFalse(handled);
    }
}

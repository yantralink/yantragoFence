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
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Tests for FenceFaultTimeoutSweeper — the pulse-timeout episode closer
 * (docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
 */
class FenceFaultTimeoutSweeperTest {

    private AlertRepository alertRepository;
    private CanonicalAlertService canonicalAlertService;
    private StringRedisTemplate redisTemplate;
    private ValueOperations<String, String> valueOps;
    private JdbcTemplate jdbcTemplate;
    private com.yantrago.api.websocket.TelemetryBroadcastService telemetryBroadcastService;
    private FenceFaultTimeoutSweeper sweeper;

    private final UUID orgId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final long clearTimeout = 35;

    @BeforeEach
    void setUp() {
        alertRepository = mock(AlertRepository.class);
        canonicalAlertService = mock(CanonicalAlertService.class);
        redisTemplate = mock(StringRedisTemplate.class);
        valueOps = mock(ValueOperations.class);
        jdbcTemplate = mock(JdbcTemplate.class);
        telemetryBroadcastService = mock(com.yantrago.api.websocket.TelemetryBroadcastService.class);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        sweeper = new FenceFaultTimeoutSweeper(
                alertRepository, canonicalAlertService, redisTemplate, jdbcTemplate,
                telemetryBroadcastService, clearTimeout);
    }

    private Alert openIncident(UUID mid) {
        Alert a = new Alert();
        a.setId(UUID.randomUUID());
        a.setOrganizationId(orgId);
        a.setMachineId(mid);
        a.setAlertType("FENCE_FAULT");
        a.setIncidentState("OPEN");
        a.setOccurrenceCount(1);
        a.setTriggeredAt(LocalDateTime.now(ZoneOffset.UTC).minusMinutes(5));
        a.setFirstObservedAt(LocalDateTime.now(ZoneOffset.UTC).minusMinutes(5));
        a.setLastObservedAt(LocalDateTime.now(ZoneOffset.UTC).minusMinutes(5));
        return a;
    }

    @Test
    @DisplayName("no open incidents — nothing happens")
    void noOpenIncidents_noop() {
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of());

        sweeper.closeSilentEpisodes();

        verifyNoInteractions(canonicalAlertService);
    }

    @Test
    @DisplayName("fresh pulse within the clear window — episode stays open")
    void freshPulse_staysOpen() {
        Alert incident = openIncident(machineId);
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of(incident));
        long freshEpoch = Instant.now().getEpochSecond() - 10; // 10 s ago, window is 35
        when(valueOps.get("fence:pulse:" + machineId)).thenReturn(freshEpoch + ":12");

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService, never()).finalizeIncidentSilently(any(), any(), any(), anyInt(), any(), any());
        verify(redisTemplate, never()).delete(anyString());
    }

    @Test
    @DisplayName("silent episode past the clear timeout — finalized with pulse count and keys cleared")
    void silentEpisode_finalized() {
        Alert incident = openIncident(machineId);
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of(incident));
        long staleEpoch = Instant.now().getEpochSecond() - 40; // 40 s silent > 35 s window
        when(valueOps.get("fence:pulse:" + machineId)).thenReturn(staleEpoch + ":9");
        when(jdbcTemplate.queryForList(contains("SELECT id FROM devices"), eq(UUID.class), eq(machineId)))
                .thenReturn(List.of(deviceId));

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService).finalizeIncidentSilently(
                eq(orgId), eq(machineId), eq("FENCE_FAULT"),
                eq(9), eq(Instant.ofEpochSecond(staleEpoch)), contains("cleared"));
        verify(jdbcTemplate).update(contains("fence_fault_active = FALSE"), eq(machineId));
        verify(redisTemplate).delete("fence:pulse:" + machineId);
        verify(redisTemplate).delete("fence:active:" + machineId);
        // immediate WebSocket broadcast: fault cleared
        verify(telemetryBroadcastService).broadcastInputState(machineId, deviceId, null, false);
    }

    @Test
    @DisplayName("missing pulse key falls back to incident timestamps — freshly opened episode is not closed early")
    void missingKey_freshIncidentStaysOpen() {
        Alert incident = openIncident(machineId);
        // lastObservedAt fresh — episode just opened, Redis key perhaps not yet visible
        incident.setLastObservedAt(LocalDateTime.now(ZoneOffset.UTC).minusSeconds(10));
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of(incident));
        when(valueOps.get("fence:pulse:" + machineId)).thenReturn(null);

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService, never()).finalizeIncidentSilently(any(), any(), any(), anyInt(), any(), any());
    }

    @Test
    @DisplayName("missing pulse key with stale incident timestamps — finalized with zero count (stored count kept)")
    void missingKey_staleIncidentFinalized() {
        Alert incident = openIncident(machineId); // timestamps 5 min ago — stale
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of(incident));
        when(valueOps.get("fence:pulse:" + machineId)).thenReturn(null);

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService).finalizeIncidentSilently(
                eq(orgId), eq(machineId), eq("FENCE_FAULT"),
                eq(0), any(), contains("cleared"));
    }

    @Test
    @DisplayName("Redis failure never resolves incidents — sweep skips safely")
    void redisFailure_skipsSafely() {
        Alert incident = openIncident(machineId);
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN")).thenReturn(List.of(incident));
        when(valueOps.get("fence:pulse:" + machineId)).thenThrow(new RuntimeException("redis down"));

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService, never()).finalizeIncidentSilently(any(), any(), any(), anyInt(), any(), any());
    }

    @Test
    @DisplayName("one bad incident does not stop the sweep — the next one is still processed")
    void oneFailure_doesNotStopSweep() {
        UUID badMachine = UUID.randomUUID();
        UUID goodMachine = UUID.randomUUID();
        Alert bad = openIncident(badMachine);
        Alert good = openIncident(goodMachine);
        when(alertRepository.findByAlertTypeAndIncidentState("FENCE_FAULT", "OPEN"))
                .thenReturn(List.of(bad, good));
        when(valueOps.get("fence:pulse:" + badMachine)).thenThrow(new RuntimeException("boom"));
        long staleEpoch = Instant.now().getEpochSecond() - 60;
        when(valueOps.get("fence:pulse:" + goodMachine)).thenReturn(staleEpoch + ":3");

        sweeper.closeSilentEpisodes();

        verify(canonicalAlertService).finalizeIncidentSilently(
                eq(orgId), eq(goodMachine), eq("FENCE_FAULT"),
                eq(3), any(), contains("cleared"));
    }
}

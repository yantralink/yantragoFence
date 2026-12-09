package com.yantrago.api.service;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class ExpiryStateSynchronizerTest {

    private JdbcTemplate jdbcTemplate;
    private CanonicalAlertService canonicalAlertService;
    private ExpiryStateSynchronizer synchronizer;

    private final UUID orgId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID stateId = UUID.randomUUID();
    private final LocalDateTime now = LocalDateTime.of(2025, 1, 15, 12, 0, 0);

    @BeforeEach
    void setUp() {
        jdbcTemplate = mock(JdbcTemplate.class);
        canonicalAlertService = mock(CanonicalAlertService.class);
        synchronizer = new ExpiryStateSynchronizer(jdbcTemplate, canonicalAlertService, 100);
    }

    @Test
    @DisplayName("Initial device sim_expiry_date creates state without requiring a recharge row")
    void syncCreatesStateFromDeviceExpiryDate() {
        when(jdbcTemplate.queryForList(anyString(), eq(100))).thenReturn(List.of());

        synchronizer.syncDeviceExpiryStates(now);

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbcTemplate).update(sqlCaptor.capture());
        String sql = sqlCaptor.getValue();
        assertTrue(sql.contains("FROM devices d"));
        assertTrue(sql.contains("d.sim_expiry_date IS NOT NULL"));
        assertTrue(sql.contains("ON CONFLICT (cycle_key) DO NOTHING"));
        assertTrue(sql.contains("23:59:59"));
        assertTrue(sql.contains("Asia/Kolkata"));
    }

    @Test
    @DisplayName("No expiry date produces no state")
    void syncRequiresNonNullDeviceExpiryDate() {
        when(jdbcTemplate.queryForList(anyString(), eq(100))).thenReturn(List.of());

        synchronizer.syncDeviceExpiryStates(now);

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbcTemplate).update(sqlCaptor.capture());
        assertTrue(sqlCaptor.getValue().contains("WHERE d.sim_expiry_date IS NOT NULL"));
    }

    @Test
    @DisplayName("Advanced expiry resolves stale cycle and open incident as renewed")
    void advancedExpiry_resolvesStaleCycleAndIncident() {
        LocalDate newExpiry = LocalDate.of(2026, 1, 15);
        when(jdbcTemplate.queryForList(anyString(), eq(100)))
                .thenReturn(List.of(staleRow(true, java.sql.Date.valueOf(newExpiry))));
        when(jdbcTemplate.update(contains("SET resolved_at = ?"), eq(now), eq(stateId)))
                .thenReturn(1);

        synchronizer.syncDeviceExpiryStates(now);

        verify(jdbcTemplate).update(contains("SET resolved_at = ?"), eq(now), eq(stateId));
        verify(canonicalAlertService).resolveIncident(
                eq(orgId), eq(machineId), eq("SIM_EXPIRY"),
                eq("SIM recharged — expiry moved to " + newExpiry));
    }

    @Test
    @DisplayName("Stale cycle without open alert resolves silently without incident resolution")
    void staleCycleWithoutOpenAlert_doesNotResolveIncident() {
        when(jdbcTemplate.queryForList(anyString(), eq(100)))
                .thenReturn(List.of(staleRow(false, java.sql.Date.valueOf(LocalDate.of(2026, 1, 15)))));
        when(jdbcTemplate.update(contains("SET resolved_at = ?"), eq(now), eq(stateId)))
                .thenReturn(1);

        synchronizer.syncDeviceExpiryStates(now);

        verify(canonicalAlertService, never()).resolveIncident(any(), any(), any(), any());
    }

    @Test
    @DisplayName("Already-resolved stale row does not resolve incident twice")
    void alreadyResolvedStaleRow_doesNotResolveIncidentTwice() {
        when(jdbcTemplate.queryForList(anyString(), eq(100)))
                .thenReturn(List.of(staleRow(true, java.sql.Date.valueOf(LocalDate.of(2026, 1, 15)))));
        when(jdbcTemplate.update(contains("SET resolved_at = ?"), eq(now), eq(stateId)))
                .thenReturn(0);

        synchronizer.syncDeviceExpiryStates(now);

        verify(canonicalAlertService, never()).resolveIncident(any(), any(), any(), any());
    }

    @Test
    @DisplayName("Null current expiry resolves stale cycle as cleared")
    void nullCurrentExpiry_resolvesStaleCycleAsCleared() {
        when(jdbcTemplate.queryForList(anyString(), eq(100)))
                .thenReturn(List.of(staleRow(true, null)));
        when(jdbcTemplate.update(contains("SET resolved_at = ?"), eq(now), eq(stateId)))
                .thenReturn(1);

        synchronizer.syncDeviceExpiryStates(now);

        verify(canonicalAlertService).resolveIncident(
                eq(orgId), eq(machineId), eq("SIM_EXPIRY"), eq("SIM expiry cleared"));
    }

    private Map<String, Object> staleRow(boolean alertOpen, Object currentExpiryDate) {
        Map<String, Object> row = new HashMap<>();
        row.put("id", stateId);
        row.put("organization_id", orgId);
        row.put("device_id", deviceId);
        row.put("machine_id", machineId);
        row.put("alert_open", alertOpen);
        row.put("sim_expiry_date", currentExpiryDate);
        return row;
    }
}

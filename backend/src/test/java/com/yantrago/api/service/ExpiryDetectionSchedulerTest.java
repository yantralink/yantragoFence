package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Alert;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.SimpleTransactionStatus;

import java.sql.Timestamp;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class ExpiryDetectionSchedulerTest {

    private static final ZoneId CUSTOMER_ZONE = ZoneId.of("Asia/Kolkata");

    private JdbcTemplate jdbcTemplate;
    private CanonicalAlertService canonicalAlertService;
    private ExpiryStateSynchronizer expiryStateSynchronizer;
    private PlatformTransactionManager transactionManager;
    private FixedTimeProvider timeProvider;
    private ExpiryDetectionScheduler scheduler;

    private final UUID orgId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID stateId = UUID.randomUUID();
    private final UUID alertId = UUID.randomUUID();

    private LocalDateTime fixedNow;

    @BeforeEach
    void setUp() {
        jdbcTemplate = mock(JdbcTemplate.class);
        canonicalAlertService = mock(CanonicalAlertService.class);
        expiryStateSynchronizer = mock(ExpiryStateSynchronizer.class);
        transactionManager = mock(PlatformTransactionManager.class);
        lenient().when(transactionManager.getTransaction(any(TransactionDefinition.class)))
                .thenReturn(new SimpleTransactionStatus());
        fixedNow = LocalDateTime.of(2025, 1, 15, 12, 0, 0);
        timeProvider = new FixedTimeProvider(fixedNow);
        scheduler = createScheduler(timeProvider);

        lenient().when(jdbcTemplate.queryForList(anyString(), eq(UUID.class), any(), anyInt(), any()))
                .thenReturn(List.of());
    }

    private ExpiryDetectionScheduler createScheduler(TimeProvider provider) {
        return new ExpiryDetectionScheduler(jdbcTemplate, canonicalAlertService,
                expiryStateSynchronizer, new ObjectMapper(), provider, transactionManager, 100, 30, "7,3,1,0");
    }

    private Map<String, Object> createExpiryState(LocalDateTime validUntilUtc,
                                                    String milestonesFired,
                                                    boolean alertOpen,
                                                    boolean resolved) {
        Map<String, Object> row = new HashMap<>();
        row.put("id", stateId);
        row.put("organization_id", orgId);
        row.put("device_id", deviceId);
        row.put("machine_id", machineId);
        row.put("recharge_id", UUID.randomUUID());
        row.put("valid_until_utc", Timestamp.valueOf(validUntilUtc));
        row.put("milestones_fired", milestonesFired);
        row.put("alert_open", alertOpen);
        row.put("alert_id", alertOpen ? alertId : null);
        row.put("resolved_at", resolved ? Timestamp.valueOf(fixedNow) : null);
        row.put("sim_expiry_date", java.sql.Date.valueOf(customerDate(validUntilUtc)));
        return row;
    }

    private LocalDate customerDate(LocalDateTime utcDateTime) {
        return utcDateTime.atZone(ZoneOffset.UTC)
                .withZoneSameInstant(CUSTOMER_ZONE)
                .toLocalDate();
    }

    private void claimState(Map<String, Object> row) {
        when(jdbcTemplate.queryForList(anyString(), eq(UUID.class), any(), anyInt(), any()))
                .thenReturn(List.of(stateId));
        when(jdbcTemplate.queryForMap(anyString(), eq(stateId))).thenReturn(row);
    }

    private Alert alertWithId(UUID id) {
        Alert alert = new Alert();
        alert.setId(id);
        return alert;
    }

    @Test
    @DisplayName("7-day milestone: fires SIM_EXPIRY alert at 7 days before expiry")
    void milestone7Days_firesAlert() {
        LocalDateTime validUntil = fixedNow.plusDays(7);
        claimState(createExpiryState(validUntil, "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("INFO"),
                any(), any(), eq(7.0), eq("days"), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("INFO"),
                any(), any(), eq(7.0), eq("days"), any());
        verify(jdbcTemplate).update(contains("milestones_fired = ?::jsonb"),
                eq("[7]"), eq(alertId), eq(fixedNow), eq(stateId));
    }

    @Test
    @DisplayName("3-day milestone: fires WARNING severity")
    void milestone3Days_firesWarning() {
        LocalDateTime validUntil = fixedNow.plusDays(3);
        claimState(createExpiryState(validUntil, "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("WARNING"),
                any(), any(), eq(3.0), eq("days"), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("WARNING"),
                any(), any(), eq(3.0), eq("days"), any());
    }

    @Test
    @DisplayName("1-day milestone: fires CRITICAL severity")
    void milestone1Day_firesCritical() {
        LocalDateTime validUntil = fixedNow.plusDays(1);
        claimState(createExpiryState(validUntil, "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(1.0), eq("days"), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(1.0), eq("days"), any());
    }

    @Test
    @DisplayName("0-day milestone (expiry day): fires CRITICAL severity")
    void milestone0Day_firesCritical() {
        LocalDateTime validUntil = fixedNow;
        claimState(createExpiryState(validUntil, "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(0.0), eq("days"), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(0.0), eq("days"), any());
    }

    @Test
    @DisplayName("Asia/Kolkata calendar semantics: expiry day is determined in customer timezone")
    void expiryDay_usesAsiaKolkataCalendarDate() {
        LocalDateTime nowUtc = LocalDateTime.of(2025, 1, 15, 18, 30, 0); // Jan 16 in IST
        FixedTimeProvider provider = new FixedTimeProvider(nowUtc);
        scheduler = createScheduler(provider);
        LocalDateTime endOfJan16IstUtc = LocalDateTime.of(2025, 1, 16, 18, 29, 59);
        claimState(createExpiryState(endOfJan16IstUtc, "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(0.0), eq("days"), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("CRITICAL"),
                any(), any(), eq(0.0), eq("days"), any());
    }

    @Test
    @DisplayName("Initial validity cycle without recharge: milestone still fires")
    void initialValidityWithoutRecharge_firesAlert() {
        LocalDateTime validUntil = fixedNow.plusDays(7);
        Map<String, Object> row = createExpiryState(validUntil, "[]", false, false);
        row.put("recharge_id", null);
        claimState(row);
        when(canonicalAlertService.processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machineId), eq("SIM_EXPIRY"), eq("INFO"),
                any(), any(), eq(7.0), eq("days"), any());
    }

    @Test
    @DisplayName("Already-fired milestone: not duplicated on restart")
    void alreadyFiredMilestone_notDuplicated() {
        LocalDateTime validUntil = fixedNow.plusDays(7);
        claimState(createExpiryState(validUntil, "[7]", true, false));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService, never()).processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Renewal to a later expiry date resolves old cycle without firing another alert")
    void renewedExpiryDate_resolvesOldCycle() {
        LocalDateTime validUntil = fixedNow.plusDays(3);
        Map<String, Object> row = createExpiryState(validUntil, "[7]", true, false);
        row.put("sim_expiry_date", java.sql.Date.valueOf(customerDate(validUntil).plusDays(30)));
        claimState(row);

        scheduler.detectExpiryMilestones();

        verify(expiryStateSynchronizer).resolveStateAsRenewed(
                eq(stateId), eq(orgId), eq(deviceId), eq(machineId), eq(true),
                eq(customerDate(validUntil).plusDays(30)), eq(fixedNow));
        verify(canonicalAlertService, never()).processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Expired SIM (days < 0): resolves open alert")
    void expiredSim_resolvesAlert() {
        LocalDateTime validUntil = fixedNow.minusDays(1);
        claimState(createExpiryState(validUntil, "[7,3,1,0]", true, false));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).resolveIncident(
                eq(orgId), eq(machineId), eq("SIM_EXPIRY"), eq("SIM plan expired"));
    }

    @Test
    @DisplayName("Empty batch: no work done")
    void emptyBatch_noWorkDone() {
        scheduler.detectExpiryMilestones();

        verify(expiryStateSynchronizer).syncDeviceExpiryStates(fixedNow);
        verify(canonicalAlertService, never()).processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any());
        verify(canonicalAlertService, never()).resolveIncident(any(), any(), any(), any());
    }

    @Test
    @DisplayName("State not found: skipped without error")
    void stateNotFound_skipped() {
        when(jdbcTemplate.queryForList(anyString(), eq(UUID.class), any(), anyInt(), any()))
                .thenReturn(List.of(stateId));
        when(jdbcTemplate.queryForMap(anyString(), eq(stateId)))
                .thenThrow(new RuntimeException("not found"));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService, never()).processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Null valid_until: skipped")
    void nullValidUntil_skipped() {
        Map<String, Object> row = createExpiryState(fixedNow.plusDays(7), "[]", false, false);
        row.put("valid_until_utc", null);
        claimState(row);

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService, never()).processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Exception in one state does not stop processing others")
    void exceptionInOneState_doesNotStopOthers() {
        UUID state2 = UUID.randomUUID();
        UUID machine2 = UUID.randomUUID();
        when(jdbcTemplate.queryForList(anyString(), eq(UUID.class), any(), anyInt(), any()))
                .thenReturn(List.of(stateId, state2));
        when(jdbcTemplate.queryForMap(anyString(), eq(stateId)))
                .thenThrow(new RuntimeException("DB error"));

        Map<String, Object> row2 = createExpiryState(fixedNow.plusDays(7), "[]", false, false);
        row2.put("id", state2);
        row2.put("machine_id", machine2);
        when(jdbcTemplate.queryForMap(anyString(), eq(state2))).thenReturn(row2);
        when(canonicalAlertService.processAlertEvent(
                eq(machine2), any(), any(), any(), any(), any(), any(), any()))
                .thenReturn(alertWithId(UUID.randomUUID()));

        scheduler.detectExpiryMilestones();

        verify(canonicalAlertService).processAlertEvent(
                eq(machine2), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Multi-instance claiming uses SKIP LOCKED row claiming")
    void claiming_usesSkipLocked() {
        scheduler.detectExpiryMilestones();

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbcTemplate).queryForList(sqlCaptor.capture(), eq(UUID.class), any(), anyInt(), any());
        assertTrue(sqlCaptor.getValue().contains("FOR UPDATE SKIP LOCKED"));
    }

    @Test
    @DisplayName("Evaluation runs inside a transaction so alert and milestone state commit atomically")
    void evaluation_runsInsideTransaction() {
        claimState(createExpiryState(fixedNow.plusDays(7), "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any()))
                .thenReturn(alertWithId(alertId));

        scheduler.detectExpiryMilestones();

        verify(transactionManager).getTransaction(any(TransactionDefinition.class));
        verify(transactionManager).commit(any(SimpleTransactionStatus.class));
    }

    @Test
    @DisplayName("Alert processing failure rolls back the evaluation transaction")
    void alertFailure_rollsBackTransaction() {
        claimState(createExpiryState(fixedNow.plusDays(7), "[]", false, false));
        when(canonicalAlertService.processAlertEvent(
                any(), any(), any(), any(), any(), any(), any(), any()))
                .thenThrow(new RuntimeException("outbox write failed"));

        scheduler.detectExpiryMilestones();

        verify(transactionManager).rollback(any(SimpleTransactionStatus.class));
        verify(jdbcTemplate, never()).update(contains("milestones_fired"),
                any(), any(), any(), any());
    }

    private static class FixedTimeProvider implements TimeProvider {
        private final LocalDateTime now;

        FixedTimeProvider(LocalDateTime now) {
            this.now = now;
        }

        @Override
        public LocalDateTime now() {
            return now;
        }

        @Override
        public java.time.Clock clock() {
            return java.time.Clock.fixed(now.toInstant(ZoneOffset.UTC), ZoneOffset.UTC);
        }
    }
}

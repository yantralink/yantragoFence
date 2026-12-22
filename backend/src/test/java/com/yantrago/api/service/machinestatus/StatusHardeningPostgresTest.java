package com.yantrago.api.service.machinestatus;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;

import java.io.IOException;
import java.sql.Timestamp;
import java.util.Set;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class StatusHardeningPostgresTest extends StatusPostgresFixture {
    @Test
    void staleReloadDoesNotLoseRealEdgeAcrossRestart() throws IOException {
        send(100d, 12d, true);
        now = now.plusSeconds(901);
        rules(MachineStatusRulesTest.example().replace("version: 1", "version: 2"));
        sweep();
        status("UNKNOWN/UNKNOWN");
        processor = processor(Set.of(machine));
        send(20d, null, null);
        send(null, null, true);
        opens(1);
    }

    @Test
    void configurationOnlyEntryWaitsForFreshConfirmation() throws IOException {
        send(40d, 12d, true);
        now = now.plusSeconds(901);
        rules(MachineStatusRulesTest.example().replace("version: 1", "version: 2").replace("[20]", "[40]"));
        sweep();
        verify(alerts, never()).reconcileFenceFault(any(), any(), any(), any());
        send(40d, null, null);
        status("UNKNOWN/ON");
        processor = processor(Set.of(machine));
        send(null, null, true);
        verify(alerts).reconcileFenceFault(eq(org), eq(machine), any(), eq(40d));
        opens(0);
        send(100d, null, null);
        send(40d, null, null);
        opens(1);
    }

    @Test
    void reassignmentClosesOnlyOldFaultAndEstablishesFreshLegacyBaseline() {
        send(20d, 12d, true);
        db.update("""
                INSERT INTO alerts(organization_id,machine_id,alert_type,severity,message)
                VALUES (?,?,'FENCE_FAULT','WARNING','test'), (?,?,'OFFLINE','WARNING','other')
                """, org, machine, org, machine);
        UUID next = UUID.randomUUID();
        db.update("INSERT INTO machines(id, organization_id, name, machine_id) VALUES (?,?,'next','second')", next, org);
        db.update("UPDATE devices SET machine_id=? WHERE id=?", next, id);
        assertEquals("RESOLVED", db.queryForObject(
                "SELECT incident_state FROM alerts WHERE alert_type='FENCE_FAULT'", String.class));
        assertEquals("OPEN", db.queryForObject("SELECT incident_state FROM alerts WHERE alert_type='OFFLINE'", String.class));
        assertEquals(0, db.queryForObject("SELECT count(*) FROM event_outbox", Integer.class));
        send(100d, null, null);
        verify(legacy).evaluate(eq(org), eq(next), isNull(), eq(100d), any());
    }

    @Test
    void delayedAndFutureFramesDoNotPoisonAuxiliaryFieldsOrFreshness() {
        var delayed = packet(null, 11d, null);
        delayed.setGsmSignal(1);
        delayed.setCharging(false);
        delayed.setFencingState("OFF");
        var latest = packet(null, null, null);
        latest.setGsmSignal(4);
        latest.setCharging(true);
        latest.setFencingState("ON");
        processor.ingest(latest, ignored -> {});
        var result = processor.ingest(delayed, ignored -> {}, ignored -> fail("stale relay"));
        assertNull(result.gsm());
        assertNull(result.charging());
        assertNull(result.relay());
        assertEquals(11d, result.voltage());
        delayed.setTimestamp(now.plusSeconds(301));
        assertNull(processor.ingest(delayed, ignored -> {}, ignored -> fail("future relay")));
        assertEquals("4/true", db.queryForObject("SELECT gsm_signal || '/' || charging FROM devices", String.class));
        var last = db.queryForObject("SELECT last_telemetry_at FROM devices", Timestamp.class);
        assertEquals(latest.getTimestamp().toEpochMilli(), last.toInstant().toEpochMilli(), 1);
    }

    @Test
    void backlogDrainsAcrossLimitedPassesAndSkipsRowsAlreadyUpdated() {
        send(100d, 12d, true);
        db.update("""
                INSERT INTO devices(organization_id,imei,protocol_type,status_next_expiry)
                SELECT ?, 'extra-' || i, 'CONCOX_V5', now() - interval '2 minutes' FROM generate_series(1,7) i
                """, org);
        var worker = new StatusSweep(processor, clock, broadcast, 2, 2, 10000);
        assertEquals("DEGRADED", worker.health().getStatus().getCode());
        worker.sweep();
        assertEquals(3L, processor.backlog().pending());
        worker.sweep();
        assertEquals(0L, processor.backlog().pending());
        now = now.plusSeconds(902);
        assertTrue(processor.due(new UUID(0, 0), 10).contains(id));
        send(100d, null, null);
        var before = db.queryForObject("SELECT status_evaluated_at FROM devices WHERE id=?", Timestamp.class, id);
        now = now.plusSeconds(1);
        processor.reconcileDue(id);
        assertEquals(before, db.queryForObject("SELECT status_evaluated_at FROM devices WHERE id=?", Timestamp.class, id));
    }
}

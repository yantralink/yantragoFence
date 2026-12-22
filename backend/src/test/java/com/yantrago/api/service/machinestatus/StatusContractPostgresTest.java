package com.yantrago.api.service.machinestatus;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.machine.MachineStatusSnapshot;
import com.yantrago.api.queue.TelemetryConsumer;
import com.yantrago.api.service.AlertGenerationService;
import com.yantrago.api.service.DeviceResolverService;
import com.yantrago.api.service.TelemetryService;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.mockito.ArgumentCaptor;
import org.springframework.messaging.simp.SimpMessagingTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.time.Instant;
import java.util.Set;

import static com.yantrago.api.service.machinestatus.MachineStatusRules.State.*;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class StatusContractPostgresTest extends StatusPostgresFixture {
    @Test
    void legacyUpdateReturnsPersistedRevisionAndDoesNotReplaceRawCharging() {
        var messages = mock(SimpMessagingTemplate.class);
        var resolver = mock(DeviceResolverService.class);
        when(resolver.resolve(id)).thenReturn(new DeviceResolverService.DeviceInfo(org, machine, "test"));
        var consumer = new TelemetryConsumer(mock(TelemetryService.class), new TelemetryBroadcastService(messages),
                resolver, mock(AlertGenerationService.class), legacy, db, null, null);
        var frame = packet(60d, 12d, true);
        frame.setCharging(false);
        consumer.handleTelemetry(frame);
        var sent = ArgumentCaptor.forClass(Object.class);
        verify(messages).convertAndSend(eq("/topic/telemetry/" + machine), sent.capture());
        var json = new ObjectMapper().valueToTree(sent.getValue());
        assertFalse(json.required("charging").asBoolean());
        assertEquals(60d, json.required("battery").asDouble());
        var status = json.required("machineStatus");
        assertEquals("ON", status.required("charging").asText());
        assertEquals("OFF", status.required("fenceFault").asText());
        assertEquals(db.queryForObject("SELECT status_revision FROM devices", Long.class),
                status.required("revision").asLong());
    }

    @Test
    void shadowUsesLegacyAndPilotUsesCalculatedDecisionForSameReading() {
        var shadow = processor(Set.of()).ingest(packet(40d, 12d, true), ignored -> {}).status();
        assertEquals(ON, shadow.fenceFault());
        assertEquals(OFF, shadow.charging());
        assertEquals(0, shadow.rulesVersion());
        var pilot = processor.ingest(packet(40d, null, null), ignored -> {}).status();
        assertEquals(OFF, pilot.fenceFault());
        assertEquals(ON, pilot.charging());
        assertTrue(pilot.revision() > shadow.revision());
        assertNotNull(pilot.validUntil());
    }

    @Test
    void reloadAndExpiryPublishOnlyAfterCommitAndDoNotRepeat(@TempDir Path dir) throws IOException {
        var primary = dir.resolve("rules.yml");
        var live = new MachineStatusRuleStore(primary, dir.resolve("backup.yml"));
        var yaml = MachineStatusRulesTest.example();
        Files.writeString(primary, yaml);
        live.reload();
        var ttl = Duration.ofMinutes(15);
        processor = new MachineStatusProcessor(new StatusDeviceRepository(db), live, legacy, alerts, clock,
                new DataSourceTransactionManager(source), Set.of(machine), ttl, ttl, ttl);
        var initial = processor.ingest(packet(40d, 12d, true), ignored -> {}).status();
        assertEquals(OFF, initial.fenceFault());
        assertEquals(ON, initial.charging());
        Files.writeString(primary, yaml.replace("version: 1", "version: 2").replace("[20]", "[40]"));
        live.reload();
        var snapshots = ArgumentCaptor.forClass(MachineStatusSnapshot.class);
        doAnswer(invocation -> {
            MachineStatusSnapshot snapshot = invocation.getArgument(2);
            assertEquals(snapshot.revision(), db.queryForObject("SELECT status_revision FROM devices", Long.class));
            return null;
        }).when(broadcast).broadcastStatus(eq(machine), eq(id), any());
        sweep();
        sweep();
        now = now.plusSeconds(901);
        sweep();
        verify(broadcast, times(2)).broadcastStatus(eq(machine), eq(id), snapshots.capture());
        assertEquals(ON, snapshots.getAllValues().get(0).fenceFault());
        assertEquals(ON, snapshots.getAllValues().get(0).charging());
        assertEquals(2L, snapshots.getAllValues().get(0).rulesVersion());
        opens(0);
        assertEquals(UNKNOWN, snapshots.getValue().fenceFault());
        assertEquals(UNKNOWN, snapshots.getValue().charging());
        assertNull(snapshots.getValue().validUntil());
    }
    @Test
    void insertInitializesBindingAndRejectsPrebindingLegacyBattery() {
        var messages = mock(SimpMessagingTemplate.class);
        var resolver = mock(DeviceResolverService.class);
        when(resolver.resolve(id)).thenReturn(new DeviceResolverService.DeviceInfo(org, machine, "test"));
        var consumer = new TelemetryConsumer(mock(TelemetryService.class), new TelemetryBroadcastService(messages),
                resolver, mock(AlertGenerationService.class), legacy, db, null, null);
        var bound = db.queryForObject("SELECT status_bound_at FROM devices WHERE id=?", java.sql.Timestamp.class, id);
        assertNotNull(bound);
        consumer.handleTelemetry(new com.yantrago.shared.queue.TelemetryMessage(id, null, 12d, 20d, null,
                null, true, bound.toInstant().minusMillis(1)));
        assertNull(db.queryForObject("SELECT battery_pct FROM devices WHERE id=?", Double.class, id));
        var revision = db.queryForObject("SELECT status_revision FROM devices WHERE id=?", Long.class, id);
        consumer.handleTelemetry(new com.yantrago.shared.queue.TelemetryMessage(id, null, 12d, 20d, null,
                null, true, Instant.now()));
        assertEquals(20d, db.queryForObject("SELECT battery_pct FROM devices WHERE id=?", Double.class, id));
        assertEquals(revision + 1, db.queryForObject("SELECT status_revision FROM devices WHERE id=?", Long.class, id));
    }

    @Test
    void staleLegacyBatteryDoesNotOverwriteStateOrAdvanceRevision() {
        var messages = mock(SimpMessagingTemplate.class);
        var resolver = mock(DeviceResolverService.class);
        when(resolver.resolve(id)).thenReturn(new DeviceResolverService.DeviceInfo(org, machine, "test"));
        var consumer = new TelemetryConsumer(mock(TelemetryService.class), new TelemetryBroadcastService(messages),
                resolver, mock(AlertGenerationService.class), legacy, db, null, null);
        var first = packet(100d, 12d, true);
        consumer.handleTelemetry(first);
        var revision = db.queryForObject("SELECT status_revision FROM devices WHERE id=?", Long.class, id);
        consumer.handleTelemetry(new com.yantrago.shared.queue.TelemetryMessage(id, null, 12d, 20d, null,
                null, true, first.getTimestamp().minusSeconds(10)));
        assertEquals(100d, db.queryForObject("SELECT battery_pct FROM devices WHERE id=?", Double.class, id));
        assertEquals(revision, db.queryForObject("SELECT status_revision FROM devices WHERE id=?", Long.class, id));
        var frames = ArgumentCaptor.forClass(Object.class);
        verify(messages, times(2)).convertAndSend(eq("/topic/telemetry/" + machine), frames.capture());
        @SuppressWarnings("unchecked")
        var rejectedFrame = (java.util.Map<String, Object>) frames.getAllValues().get(1);
        assertNull(rejectedFrame.get("battery"));
        assertNull(rejectedFrame.get("machineStatus"));
    }

    @Test
    void staleLegacyPacketDoesNotOverwriteNewerIndependentRawObservations() {
        var messages = mock(SimpMessagingTemplate.class);
        var resolver = mock(DeviceResolverService.class);
        when(resolver.resolve(id)).thenReturn(new DeviceResolverService.DeviceInfo(org, machine, "test"));
        var consumer = new TelemetryConsumer(mock(TelemetryService.class), new TelemetryBroadcastService(messages),
                resolver, mock(AlertGenerationService.class), legacy, db, null, null);
        var firstAt = Instant.now();
        consumer.handleTelemetry(new com.yantrago.shared.queue.TelemetryMessage(id, null, 13d, 100d, 4,
                true, true, firstAt));
        consumer.handleTelemetry(new com.yantrago.shared.queue.TelemetryMessage(id, null, 11d, 20d, 1,
                false, false, firstAt.minusSeconds(10)));
        assertEquals(13d, db.queryForObject("SELECT voltage FROM devices WHERE id=?", Double.class, id));
        assertEquals(100d, db.queryForObject("SELECT battery_pct FROM devices WHERE id=?", Double.class, id));
        assertEquals(4, db.queryForObject("SELECT gsm_signal FROM devices WHERE id=?", Integer.class, id));
        assertEquals(Boolean.TRUE, db.queryForObject("SELECT charging FROM devices WHERE id=?", Boolean.class, id));
        assertEquals(Boolean.TRUE, db.queryForObject("SELECT ignition_on FROM devices WHERE id=?", Boolean.class, id));
    }

}

package com.yantrago.api.service.machinestatus;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Alert;
import com.yantrago.api.repository.AlertRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.CanonicalAlertService;
import com.yantrago.api.service.TimeProvider;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import com.yantrago.shared.queue.TelemetryMessage;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.data.jpa.repository.support.JpaRepositoryFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.orm.jpa.JpaTransactionManager;
import org.springframework.orm.jpa.LocalContainerEntityManagerFactoryBean;
import org.springframework.orm.jpa.SharedEntityManagerCreator;
import org.springframework.orm.jpa.vendor.HibernateJpaVendorAdapter;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static java.nio.charset.StandardCharsets.UTF_8;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/** Run only on a disposable local PostgreSQL cluster. Uses a new isolated schema per run. */
abstract class StatusPostgresFixture {
    JdbcTemplate db;
    DriverManagerDataSource source;
    final UUID org = UUID.randomUUID();
    final UUID machine = UUID.randomUUID();
    final UUID id = UUID.randomUUID();
    final CanonicalAlertService alerts = mock(CanonicalAlertService.class);
    final BatteryStateAlertService legacy = mock(BatteryStateAlertService.class);
    final MachineStatusRuleStore store = mock(MachineStatusRuleStore.class);
    final TimeProvider clock = mock(TimeProvider.class);
    final TelemetryBroadcastService broadcast = mock(TelemetryBroadcastService.class);
    Instant now = Instant.now().plusSeconds(1);
    MachineStatusProcessor processor;

    private void schema() throws IOException {
        String url = "jdbc:postgresql://127.0.0.1:" + System.getenv("BR05_TEST_PG_PORT") + "/postgres";
        String schema = "br05_" + UUID.randomUUID().toString().replace("-", "");
        source = new DriverManagerDataSource(url, "postgres", "");
        db = new JdbcTemplate(source);
        db.execute("CREATE SCHEMA " + schema);
        source.setUrl(url + "?currentSchema=" + schema);
        for (int version : List.of(1, 2, 3, 4, 9, 17, 22, 33, 35, 49, 61, 65)) {
            try (var files = Files.newDirectoryStream(Path.of("../database/migrations"), "V" + version + "__*.sql")) {
                db.execute(Files.readString(files.iterator().next()));
            }
        }
    }

    @BeforeEach
    void setup() throws IOException {
        schema();
        db.update("INSERT INTO organizations(id, name, slug) VALUES (?, 'test', ?)", org, org.toString());
        db.update("INSERT INTO machines(id, organization_id, name, machine_id) VALUES (?, ?, 'test', ?)",
                machine, org, machine.toString().substring(0, 18));
        db.update("INSERT INTO devices(id, organization_id, machine_id, imei, protocol_type) VALUES (?, ?, ?, ?, 'CONCOX_V5')",
                id, org, machine, id.toString().substring(0, 18));
        // Migration and schema setup can exceed one second under parallel test
        // load. Start the deterministic measurement clock after the database's
        // binding boundary, never from the test object's construction time.
        now = db.queryForObject("SELECT clock_timestamp()", java.sql.Timestamp.class).toInstant().plusSeconds(1);
        rules(MachineStatusRulesTest.example());
        when(clock.clock()).thenAnswer(i -> Clock.fixed(now, ZoneOffset.UTC));
        when(alerts.processAlertEvent(any(), any(), any(), any(), any(), any(), any(), any()))
                .thenReturn(new Alert());
        processor = processor(Set.of(machine));
    }

    MachineStatusProcessor processor(Set<UUID> pilot) {
        var ttl = Duration.ofMinutes(15);
        return new MachineStatusProcessor(new StatusDeviceRepository(db), store, legacy, alerts, clock,
                new DataSourceTransactionManager(source), pilot, ttl, ttl, ttl);
    }

    void rules(String yaml) throws IOException {
        when(store.current()).thenReturn(Optional.of(RuleFileValidator.parse(yaml.getBytes(UTF_8))));
    }

    void sweep() {
        new StatusSweep(processor, clock, broadcast, 100, 5, 5000).sweep();
    }

    TelemetryMessage packet(Double battery, Double voltage, Boolean acc) {
        now = now.plusSeconds(1);
        return new TelemetryMessage(id, null, voltage, battery, null, null, acc, now);
    }

    void send(Double battery, Double voltage, Boolean acc) {
        assertNotNull(processor.ingest(packet(battery, voltage, acc), binding -> assertEquals(org, binding.organizationId())));
    }

    void status(String expected) {
        assertEquals(expected, db.queryForObject(
                "SELECT status_fault || '/' || status_charging FROM devices WHERE id=?", String.class, id));
    }

    void opens(int count) {
        verify(alerts, times(count)).processAlertEvent(eq(machine), eq("FENCE_FAULT"), eq("WARNING"),
                anyString(), any(), anyDouble(), eq("PERCENT"), isNull());
    }

}

@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class MachineStatusPostgresTest extends StatusPostgresFixture {
    @Test
    void jpaAndJdbcCommitOneOutboxEventWithSilentReconciliation() throws IOException {
        var factory = new LocalContainerEntityManagerFactoryBean();
        factory.setDataSource(source);
        factory.setPackagesToScan(Alert.class.getPackageName());
        factory.setJpaVendorAdapter(new HibernateJpaVendorAdapter());
        factory.afterPropertiesSet();
        try {
            var emf = factory.getObject();
            var repositories = new JpaRepositoryFactory(SharedEntityManagerCreator.createSharedEntityManager(emf));
            var canonical = new CanonicalAlertService(repositories.getRepository(AlertRepository.class),
                    repositories.getRepository(MachineRepository.class), db, new ObjectMapper().findAndRegisterModules());
            var ttl = Duration.ofMinutes(15);
            processor = new MachineStatusProcessor(new StatusDeviceRepository(db), store, legacy, canonical, clock,
                    new JpaTransactionManager(emf), Set.of(machine), ttl, ttl, ttl);
            verifyIncidentLifecycle();
        } finally {
            factory.destroy();
        }
    }

    private void verifyIncidentLifecycle() throws IOException {
        send(100d, 12d, true);
        send(20d, null, null);
        send(0d, null, null);
        send(null, null, false);
        send(40d, null, true);
        rules(MachineStatusRulesTest.example().replace("version: 1", "version: 2").replace("[20]", "[40]"));
        sweep();
        status("ON/ON");
        assertEquals(1, db.queryForObject("SELECT count(*) FROM event_outbox WHERE organization_id=?", Integer.class, org));
        for (String state : List.of("OPEN", "RESOLVED")) {
            assertEquals(1, db.queryForObject("SELECT count(*) FROM alerts WHERE machine_id=? AND incident_state=?",
                    Integer.class, machine, state));
        }
    }

    @Test
    void partialReadingsTriggersAndRecoveryAfterExpiry() {
        send(100d, 12.4, true);
        send(20d, null, null);
        send(20d, null, null);
        send(0d, null, null);
        status("ON/ON");
        send(null, null, false);
        status("OFF/ON");
        send(null, 10d, true);
        send(null, 9.99, null);
        status("OFF/OFF");
        send(null, 10d, null);
        status("ON/ON");
        now = now.plusSeconds(901);
        sweep();
        status("UNKNOWN/UNKNOWN");
        processor = processor(Set.of(machine));
        send(0d, 10d, true);
        status("ON/ON");
        send(40d, null, false);
        status("OFF/ON");
        send(100d, null, null);
        status("OFF/OFF");
        opens(3);
        verifyNoInteractions(legacy);
    }

    @Test
    void missingRulesMakePersistedStatusUnavailableAndRecoveryIsSilent() throws IOException {
        send(100d, 12d, true);
        when(store.current()).thenReturn(Optional.empty());
        sweep();
        status("UNKNOWN/UNKNOWN");
        send(20d, null, null);
        rules(MachineStatusRulesTest.example());
        sweep();
        status("ON/OFF");
        opens(0);
        verify(alerts).reconcileFenceFault(eq(org), eq(machine), any(), eq(20d));
        verifyNoInteractions(legacy);
    }

    @Test
    void expiredVoltageIsNotRefreshedByBatteryOrDuplicate() {
        var first = packet(0d, 12d, true);
        processor.ingest(first, ignored -> {});
        now = now.plusSeconds(890);
        send(0d, null, true);
        now = now.plusSeconds(12);
        processor.ingest(first, ignored -> {});
        status("UNKNOWN/UNKNOWN");
        send(null, 10d, null);
        status("ON/ON");
        opens(0);
    }

    @Test
    void rejectsStaleFieldsButAcceptsNewerVoltageFromSamePacket() {
        send(0d, null, false);
        var delayed = packet(20d, 12d, true);
        send(0d, null, false);
        var accepted = processor.ingest(delayed, ignored -> {});
        assertNull(accepted.battery());
        assertNull(accepted.acc());
        assertEquals(12d, accepted.voltage());
        status("OFF/ON");
        opens(0);
    }

    @Test
    void concurrentRedeliveryEmitsOnlyOneOpen() throws Exception {
        send(100d, 12d, true);
        var fault = packet(20d, null, null);
        var pool = Executors.newFixedThreadPool(4);
        try {
            var tasks = java.util.stream.IntStream.range(0, 8)
                    .mapToObj(i -> pool.submit(() -> processor.ingest(fault, ignored -> {}))).toList();
            int accepted = 0;
            for (var task : tasks) if (task.get(10, TimeUnit.SECONDS) != null) accepted++;
            assertEquals(1, accepted);
        } finally {
            pool.shutdownNow();
        }
        opens(1);
        assertEquals(2L, db.queryForObject("SELECT status_revision FROM devices WHERE id=?", Long.class, id));
    }

    @Test
    void failureRollsBackHistoryAndBaselineSoRetryCanOpen() {
        send(100d, null, true);
        var fault = packet(20d, null, null);
        when(alerts.processAlertEvent(any(), any(), any(), any(), any(), any(), any(), any()))
                .thenThrow(new IllegalStateException("outbox unavailable")).thenReturn(new Alert());
        assertThrows(IllegalStateException.class, () -> processor.ingest(fault, ignored ->
                db.update("UPDATE machines SET name='rolled back' WHERE id=?", machine)));
        assertEquals("test", db.queryForObject("SELECT name FROM machines WHERE id=?", String.class, machine));
        status("OFF/OFF");
        processor.ingest(fault, ignored -> {});
        status("ON/OFF");
    }

    @Test
    void shadowDoesNotPublishAndSwitchReconcilesSilently() {
        processor = processor(Set.of());
        send(20d, 12d, true);
        verifyNoInteractions(alerts);
        verify(legacy).evaluate(eq(org), eq(machine), isNull(), eq(20d), any());
        processor = processor(Set.of(machine));
        sweep();
        verify(alerts).reconcileFenceFault(eq(org), eq(machine), any(), eq(20d));
        opens(0);
    }

    @Test
    void reloadBeforePacketSeparatesSilentBaselineFromRealEdge() throws IOException {
        send(20d, 12d, true);
        opens(0);
        rules(MachineStatusRulesTest.example().replace("version: 1", "version: 2").replace("[20]", "[10]"));
        send(10d, null, null);
        verify(alerts).resolveIncidentSilently(eq(org), eq(machine), eq("FENCE_FAULT"), contains("configuration"));
        opens(1);
        sweep();
        opens(1);
    }

    @Test
    void rebindingResetsFreshnessAndRejectsCrossTenantMachine() {
        send(0d, 12d, true);
        db.update("UPDATE devices SET machine_id=NULL WHERE id=?", id);
        status("UNKNOWN/UNKNOWN");
        var old = packet(20d, null, true);
        old.setTimestamp(Instant.EPOCH);
        assertNull(processor.ingest(old, ignored -> fail("stale binding")));
        UUID other = UUID.randomUUID();
        db.update("INSERT INTO organizations(id, name, slug) VALUES (?, 'other', ?)", other, other.toString());
        db.update("UPDATE devices SET organization_id=?, machine_id=? WHERE id=?", other, machine, id);
        assertNull(processor.ingest(packet(20d, null, true), ignored -> fail("cross-tenant")));
        verifyNoInteractions(alerts);
    }
}

package com.yantrago.api.service.machinestatus;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Alert;
import com.yantrago.api.queue.TelemetryConsumer;
import com.yantrago.api.queue.TelemetryRecovery;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.TelemetryRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.TenantGuard;
import com.yantrago.api.service.AlertGenerationService;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.DeviceResolverService;
import com.yantrago.api.service.OwnerContextService;
import com.yantrago.api.service.TelemetryService;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import com.yantrago.shared.queue.TelemetryMessage;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.messaging.simp.SimpMessagingTemplate;

import javax.sql.DataSource;
import java.io.PrintWriter;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.SQLException;
import java.sql.SQLFeatureNotSupportedException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.logging.Logger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * Phase 4 small replay at the consumer boundary. This measures local incremental
 * cost and correctness evidence only; it is not a broker, TCP or fleet-capacity test.
 */
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
@EnabledIfEnvironmentVariable(named = "BR05_PHASE4_PERF", matches = "true")
class Phase4PerformancePostgresTest extends StatusPostgresFixture {
    private static final List<Step> SCRIPT = List.of(
            new Step(100d, 12.4, true),
            new Step(20d, null, null),
            new Step(20d, null, null),
            new Step(0d, null, null),
            new Step(null, null, false),
            new Step(null, 10d, true),
            new Step(null, 9.9, null),
            new Step(null, 10d, null),
            new Step(40d, null, false),
            new Step(100d, null, null));

    @Test
    void consumerBoundaryReplayMeasuresTenAndFiftyDevices() throws Exception {
        executeMigration7();
        var results = new ArrayList<Result>();
        for (int size : List.of(10, 50)) {
            results.add(replay(size, false));
            results.add(replay(size, true));
        }
        writeEvidence(results);
    }

    private Result replay(int size, boolean server) throws Exception {
        var counting = new CountingDataSource(source);
        var jdbc = new JdbcTemplate(counting);
        var fleet = createFleet(size);
        now = db.queryForObject("SELECT clock_timestamp()", java.sql.Timestamp.class).toInstant().plusMillis(100);
        var resolver = mock(DeviceResolverService.class);
        when(resolver.resolve(any())).thenAnswer(invocation -> {
            Binding binding = fleet.get(invocation.getArgument(0));
            return binding == null ? null : new DeviceResolverService.DeviceInfo(org, binding.machine(), binding.imei());
        });
        var telemetry = telemetryService(jdbc);
        var broadcast = new TelemetryBroadcastService(mock(SimpMessagingTemplate.class));
        var battery = mock(BatteryStateAlertService.class);
        MachineStatusProcessor serverProcessor = null;
        TelemetryRecovery recovery = null;
        if (server) {
            var ttl = Duration.ofMinutes(15);
            var pilots = fleet.values().stream().map(Binding::machine)
                    .collect(java.util.stream.Collectors.toSet());
            serverProcessor = new MachineStatusProcessor(new StatusDeviceRepository(jdbc), store, battery, alerts,
                    clock, new DataSourceTransactionManager(counting), pilots, ttl, ttl, ttl);
            recovery = mock(TelemetryRecovery.class);
        }
        var consumer = new TelemetryConsumer(telemetry, broadcast, resolver, mock(AlertGenerationService.class),
                battery, jdbc, serverProcessor, recovery);
        warmUp(consumer, fleet.values().iterator().next());
        counting.reset();
        var timings = new ArrayList<Long>();
        long started = System.nanoTime();
        int messages = 0;
        for (Step step : SCRIPT) {
            for (Binding binding : fleet.values()) {
                long before = System.nanoTime();
                consumer.handleTelemetry(packet(binding, step));
                timings.add(System.nanoTime() - before);
                messages++;
            }
        }
        long elapsedNanos = System.nanoTime() - started;
        assertFinalState(fleet, server);
        return new Result(server ? "server" : "legacy", size, messages,
                elapsedNanos / 1_000_000d, percentile(timings, 50) / 1_000_000d,
                percentile(timings, 95) / 1_000_000d, counting.count(),
                counting.count() / (double) messages, messages * 1_000_000_000d / elapsedNanos);
    }

    private TelemetryService telemetryService(JdbcTemplate jdbc) {
        return new TelemetryService(new TelemetryRepository(jdbc), mock(MachineRepository.class),
                mock(OwnerContextService.class), mock(TenantGuard.class), mock(MachineAccessPolicy.class));
    }

    private Map<UUID, Binding> createFleet(int size) {
        var fleet = new java.util.LinkedHashMap<UUID, Binding>();
        for (int index = 0; index < size; index++) {
            UUID machineId = UUID.randomUUID();
            UUID deviceId = UUID.randomUUID();
            String suffix = String.format("%08x%010d", index, System.nanoTime() % 10_000_000_000L).substring(0, 18);
            db.update("INSERT INTO machines(id, organization_id, name, machine_id) VALUES (?, ?, 'phase4', ?)",
                    machineId, org, suffix);
            db.update("INSERT INTO devices(id, organization_id, machine_id, imei, protocol_type) VALUES (?, ?, ?, ?, 'CONCOX_V5')",
                    deviceId, org, machineId, suffix);
            fleet.put(deviceId, new Binding(deviceId, machineId, suffix));
        }
        return fleet;
    }

    private TelemetryMessage packet(Binding binding, Step step) {
        now = now.plusMillis(10);
        return new TelemetryMessage(binding.device(), binding.imei(), step.voltage(), step.battery(),
                4, true, step.acc(), now);
    }

    private void warmUp(TelemetryConsumer consumer, Binding binding) {
        for (int index = 0; index < 3; index++) {
            consumer.handleTelemetry(packet(binding, new Step(100d, 12.4, true)));
        }
    }

    private void assertFinalState(Map<UUID, Binding> fleet, boolean server) {
        for (Binding binding : fleet.values()) {
            if (server) {
                assertEquals("OFF/OFF", db.queryForObject(
                        "SELECT status_fault || '/' || status_charging FROM devices WHERE id=?",
                        String.class, binding.device()));
            } else {
                assertEquals(100d, db.queryForObject("SELECT battery_pct FROM devices WHERE id=?",
                        Double.class, binding.device()));
            }
        }
    }

    private void executeMigration7() throws Exception {
        try (var files = Files.newDirectoryStream(Path.of("../database/migrations"), "V7__*.sql")) {
            db.execute(Files.readString(files.iterator().next()));
        }
    }

    private static double percentile(List<Long> values, int percentile) {
        var sorted = values.stream().sorted(Comparator.naturalOrder()).toList();
        return sorted.get(Math.min(sorted.size() - 1, (int) Math.ceil(sorted.size() * percentile / 100d) - 1));
    }

    private void writeEvidence(List<Result> results) throws Exception {
        Path output = Path.of("build/reports/phase4/phase4-measurement.json");
        Files.createDirectories(output.getParent());
        var evidence = new HashMap<String, Object>();
        evidence.put("scope", "consumer-boundary small replay; no live broker/TCP/mobile; alert persistence and rule evaluation are mocked symmetrically");
        evidence.put("scriptSteps", SCRIPT.size());
        evidence.put("java", System.getProperty("java.version"));
        evidence.put("os", System.getProperty("os.name"));
        evidence.put("processors", Runtime.getRuntime().availableProcessors());
        evidence.put("results", results);
        new ObjectMapper().writerWithDefaultPrettyPrinter().writeValue(output.toFile(), evidence);
    }

    private record Step(Double battery, Double voltage, Boolean acc) {}
    private record Binding(UUID device, UUID machine, String imei) {}
    private record Result(String mode, int devices, int messages, double wallMs, double p50Ms, double p95Ms,
                          int statements, double statementsPerMessage, double messagesPerSecond) {}

    private static final class CountingDataSource implements DataSource {
        private final DataSource delegate;
        private final AtomicInteger statements = new AtomicInteger();

        private CountingDataSource(DataSource delegate) {
            this.delegate = delegate;
        }

        int count() {
            return statements.get();
        }

        void reset() {
            statements.set(0);
        }

        @Override
        public Connection getConnection() throws SQLException {
            return count(delegate.getConnection());
        }

        @Override
        public Connection getConnection(String username, String password) throws SQLException {
            return count(delegate.getConnection(username, password));
        }

        private Connection count(Connection connection) {
            return (Connection) Proxy.newProxyInstance(connection.getClass().getClassLoader(),
                    new Class<?>[]{Connection.class}, (proxy, method, args) -> {
                        try {
                            Object result = method.invoke(connection, args);
                            if (method.getName().startsWith("prepareStatement")
                                    || method.getName().startsWith("prepareCall")
                                    || method.getName().startsWith("createStatement")) {
                                statements.incrementAndGet();
                            }
                            return result;
                        } catch (InvocationTargetException exception) {
                            throw exception.getTargetException();
                        }
                    });
        }

        @Override public PrintWriter getLogWriter() throws SQLException { return delegate.getLogWriter(); }
        @Override public void setLogWriter(PrintWriter out) throws SQLException { delegate.setLogWriter(out); }
        @Override public void setLoginTimeout(int seconds) throws SQLException { delegate.setLoginTimeout(seconds); }
        @Override public int getLoginTimeout() throws SQLException { return delegate.getLoginTimeout(); }
        @Override public Logger getParentLogger() throws SQLFeatureNotSupportedException { return delegate.getParentLogger(); }
        @Override public <T> T unwrap(Class<T> type) throws SQLException { return delegate.unwrap(type); }
        @Override public boolean isWrapperFor(Class<?> type) throws SQLException { return delegate.isWrapperFor(type); }
    }
}

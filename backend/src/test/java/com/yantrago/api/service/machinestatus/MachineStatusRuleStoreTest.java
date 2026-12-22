package com.yantrago.api.service.machinestatus;

import com.yantrago.api.service.machinestatus.MachineStatusRules.Decision;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.mockito.Mockito;
import org.springframework.boot.actuate.health.SimpleStatusAggregator;
import org.springframework.boot.actuate.health.Status;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.scheduling.annotation.EnableScheduling;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

import static com.yantrago.api.service.machinestatus.MachineStatusRules.State.*;
import static org.awaitility.Awaitility.await;
import static org.junit.jupiter.api.Assertions.*;

class MachineStatusRuleStoreTest {
    @TempDir Path directory;
    private Path source;
    private Path backup;
    private String original;
    private String changed;

    @BeforeEach
    void setup() throws IOException {
        source = directory.resolve("rules.yml");
        backup = directory.resolve("last-good.yml");
        original = MachineStatusRulesTest.example();
        changed = original.replace("version: 1", "version: 2")
                .replace("[20]", "[10]").replace("[40]", "[20]").replace("10.0", "11.5");
    }

    private MachineStatusRuleStore start() {
        var store = new MachineStatusRuleStore(source, backup);
        store.initialize();
        return store;
    }

    @EnableScheduling
    static class Scheduling {}

    @Test
    void schedulerDetectsRepeatedAtomicReplacementsWithoutManualReload() throws IOException {
        Files.writeString(source, original);
        new ApplicationContextRunner().withUserConfiguration(Scheduling.class, MachineStatusRuleStore.class)
                .withPropertyValues("machine-status.rules-file=" + source, "machine-status.reload-ms=50")
                .run(context -> {
                    var store = context.getBean("machine-status-rules", MachineStatusRuleStore.class);
                    assertHealth(store, "UP");
                    publish(changed);
                    await().atMost(5, TimeUnit.SECONDS).until(() -> store.current().orElseThrow().version() == 2);
                    var rules = store.current().orElseThrow();
                    assertEquals(new Decision(2, OFF, ON), rules.evaluate(20d, 12d, true));
                    assertEquals(new Decision(2, OFF, OFF), rules.evaluate(0d, 11d, true));
                    publish(original.replace("version: 1", "version: 3"));
                    await().atMost(5, TimeUnit.SECONDS).until(() -> store.current().orElseThrow().version() == 3);
                    assertEquals(new Decision(3, ON, ON), store.current().orElseThrow().evaluate(0d, 11d, true));
                });
    }

    private void publish(String content) throws IOException {
        Path candidate = Files.writeString(directory.resolve("candidate.yml"), content);
        Files.move(candidate, source, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    }

    @Test
    void invalidBytesAreParsedOnceUntilCorrected() throws IOException {
        Files.writeString(source, original);
        var store = start();
        try (var validator = Mockito.mockStatic(RuleFileValidator.class, Mockito.CALLS_REAL_METHODS)) {
            for (String invalid : new String[]{"bad: [", changed.replace("[10]", "[11]")}) {
                Files.writeString(source, invalid);
                store.reload();
                store.reload();
                assertHealth(store, "DEGRADED");
                validator.verify(() -> RuleFileValidator.parse(Files.readAllBytes(source)));
            }
            Files.writeString(source, changed);
            store.reload();
            assertHealth(store, "UP");
            assertEquals(2L, store.health().getDetails().get("version"));
        }
    }

    @Test
    void missingPrimaryRetainsBackupAndRecoversWhenSameContentReturns() throws IOException {
        Files.writeString(source, original);
        var store = start();
        Files.delete(source);
        store.reload();
        assertHealth(store, "DEGRADED");
        var restarted = start();
        assertHealth(restarted, "DEGRADED");
        assertEquals(store.current(), restarted.current());
        Files.writeString(source, original);
        restarted.reload();
        assertHealth(restarted, "UP");
    }

    private void assertHealth(MachineStatusRuleStore store, String expected) {
        Status status = store.health().getStatus();
        assertEquals(expected, status.getCode());
        if (!status.equals(Status.UP)) {
            assertEquals(Status.UP, new SimpleStatusAggregator().getAggregateStatus(Set.of(Status.UP, status)));
        }
    }

    @Test
    void springLoaderIsOptInAndInitializesFromConfiguredFile() throws IOException {
        var runner = new ApplicationContextRunner().withUserConfiguration(MachineStatusRuleStore.class);
        runner.run(context -> assertTrue(context.getBeansOfType(MachineStatusRuleStore.class).isEmpty()));
        Files.writeString(source, original);
        runner.withPropertyValues("machine-status.rules-file=" + source).run(context -> {
            assertEquals(1, context.getBean(MachineStatusRuleStore.class).current().orElseThrow().version());
            assertTrue(Files.exists(Path.of(source + ".last-good")));
        });
    }

    @Test
    void invalidStartupRecoversWithoutRestartAndUnchangedFileIsNoOp() throws IOException {
        Files.writeString(backup, "invalid");
        var store = start();
        assertTrue(store.current().isEmpty());
        Files.writeString(source, original);
        store.reload();
        var snapshot = store.current().orElseThrow();
        store.reload();
        assertSame(snapshot, store.current().orElseThrow());
        assertThrows(UnsupportedOperationException.class, () -> snapshot.charging().conditions().clear());
    }

    @Test
    void protectsLastGoodThroughFailuresRestartAndVersionedRollback() throws IOException {
        Files.writeString(source, changed);
        var store = start();
        assertEquals(new Decision(2, OFF, OFF), store.current().orElseThrow().evaluate(0d, 11d, true));
        for (String bad : new String[]{original, changed.replace("11.5", "10.0"), "bad: [", "x".repeat(16385)}) {
            Files.writeString(source, bad);
            store.reload();
            assertEquals(2, store.current().orElseThrow().version());
            assertEquals(changed, Files.readString(backup));
        }
        var restarted = start();
        assertEquals(2, restarted.current().orElseThrow().version());
        Files.writeString(source, original.replace("version: 1", "version: 3"));
        restarted.reload();
        assertEquals(new Decision(3, ON, ON), restarted.current().orElseThrow().evaluate(0d, 11d, true));
        assertEquals(3, start().current().orElseThrow().version());
    }

    @Test
    void failedBackupRetriesUnchangedCandidateOnceDirectoryIsAvailable() throws IOException {
        Files.writeString(source, original);
        var store = new MachineStatusRuleStore(source, directory.resolve("missing/backup.yml"));
        store.initialize();
        assertTrue(store.current().isEmpty());
        assertHealth(store, "UNAVAILABLE");
        Files.createDirectory(directory.resolve("missing"));
        store.reload();
        assertHealth(store, "UP");
        assertEquals(original, Files.readString(directory.resolve("missing/backup.yml")));
    }

    @Test
    void concurrentReaderSeesCompleteVersionsOnly() throws Exception {
        Files.writeString(source, original);
        var store = start();
        var ready = new CountDownLatch(1);
        var executor = Executors.newSingleThreadExecutor();
        try {
            var result = executor.submit(() -> {
                var old = new Decision(1, ON, OFF);
                var updated = new Decision(2, OFF, ON);
                while (!Thread.currentThread().isInterrupted()) {
                    var decision = store.current().orElseThrow().evaluate(20d, null, true);
                    if (decision.equals(updated)) return decision;
                    assertEquals(old, decision);
                    ready.countDown();
                }
                throw new AssertionError("Interrupted before reload");
            });
            assertTrue(ready.await(5, TimeUnit.SECONDS));
            Files.writeString(source, changed);
            store.reload();
            assertEquals(2, result.get(5, TimeUnit.SECONDS).rulesVersion());
        } finally {
            executor.shutdownNow();
        }
    }
}

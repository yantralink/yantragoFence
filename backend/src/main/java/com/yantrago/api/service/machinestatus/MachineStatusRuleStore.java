package com.yantrago.api.service.machinestatus;

import jakarta.annotation.PostConstruct;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.actuate.health.Health;
import org.springframework.boot.actuate.health.HealthIndicator;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.Optional;

@Component("machine-status-rules")
@ConditionalOnProperty(name = "machine-status.rules-file")
public final class MachineStatusRuleStore implements HealthIndicator {
    private static final Logger log = LoggerFactory.getLogger(MachineStatusRuleStore.class);
    private final Path source;
    private final Path backup;
    private volatile Snapshot active;
    private String invalidChecksum;
    private String lastFailure;

    private record Snapshot(MachineStatusRules rules, String checksum) {}

    public MachineStatusRuleStore(@Value("${machine-status.rules-file}") Path source,
            @Value("${machine-status.backup-file:${machine-status.rules-file}.last-good}") Path backup) {
        this.source = source.toAbsolutePath().normalize();
        this.backup = backup.toAbsolutePath().normalize();
        if (this.source.equals(this.backup)) throw new IllegalArgumentException("Backup must be a separate file");
    }

    public Optional<MachineStatusRules> current() {
        return Optional.ofNullable(active).map(Snapshot::rules);
    }

    @Override
    public synchronized Health health() {
        // Custom statuses keep this optional component out of the default DOWN aggregation.
        if (active == null) return Health.status("UNAVAILABLE").build();
        return Health.status(lastFailure == null ? "UP" : "DEGRADED")
                .withDetail("version", active.rules().version())
                .withDetail("checksum", active.checksum())
                .build();
    }

    @PostConstruct
    void initialize() {
        if (Files.exists(backup)) {
            try {
                byte[] saved = RuleFileValidator.read(backup);
                activate(RuleFileValidator.parse(saved), checksum(saved), "last-good");
            } catch (IOException | RuntimeException ex) {
                log.warn("Invalid last-good BR05 rules: {}", ex.getClass().getSimpleName());
            }
        }
        reload();
    }

    @Scheduled(fixedDelayString = "${machine-status.reload-ms:30000}",
            initialDelayString = "${machine-status.reload-ms:30000}")
    synchronized void reload() {
        String hash = "unreadable";
        try {
            byte[] content = RuleFileValidator.read(source);
            hash = checksum(content);
            if (active != null && hash.equals(active.checksum())) {
                invalidChecksum = null;
                lastFailure = null;
                return;
            }
            if (hash.equals(invalidChecksum)) {
                lastFailure = hash;
                return;
            }
            MachineStatusRules candidate = validate(content, hash);
            // Never publish a configuration that we cannot recover after restart.
            saveBackup(content);
            activate(candidate, hash, "operator");
            invalidChecksum = null;
            lastFailure = null;
        } catch (IOException | RuntimeException ex) {
            if (!hash.equals(lastFailure)) {
                log.error("BR05 rules rejected: checksum={} reason={} retainedVersion={}", hash,
                        ex instanceof IllegalArgumentException ? ex.getMessage() : ex.getClass().getSimpleName(),
                        active == null ? "unavailable" : active.rules().version());
            }
            lastFailure = hash;
        }
    }

    private MachineStatusRules validate(byte[] content, String hash) throws IOException {
        // Only content failures are deterministic. File and backup I/O must be retried.
        try {
            MachineStatusRules candidate = RuleFileValidator.parse(content);
            if (active != null && candidate.version() <= active.rules().version()) {
                throw new IllegalArgumentException("Changed rules require a higher version");
            }
            return candidate;
        } catch (IOException | IllegalArgumentException ex) {
            invalidChecksum = hash;
            throw ex;
        }
    }

    private void saveBackup(byte[] content) throws IOException {
        Path temp = Files.createTempFile(backup.getParent(), "br05-", ".tmp");
        try {
            Files.write(temp, content);
            Files.move(temp, backup, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(temp);
        }
    }

    private void activate(MachineStatusRules rules, String hash, String origin) {
        active = new Snapshot(rules, hash);
        log.info("BR05 rules activated: version={} checksum={} source={}", rules.version(), hash, origin);
    }

    private static String checksum(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException(ex);
        }
    }
}

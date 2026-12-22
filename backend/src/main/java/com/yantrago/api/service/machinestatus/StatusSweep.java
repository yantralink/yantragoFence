package com.yantrago.api.service.machinestatus;

import com.yantrago.api.service.TimeProvider;
import com.yantrago.api.websocket.TelemetryBroadcastService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.actuate.health.Health;
import org.springframework.boot.actuate.health.HealthIndicator;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.Duration;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

@Component("machine-status-sweep")
@ConditionalOnProperty(name = "machine-status.processing-enabled", havingValue = "true")
final class StatusSweep implements HealthIndicator {
    private static final Logger log = LoggerFactory.getLogger(StatusSweep.class);
    private static final UUID START = new UUID(0, 0);
    private final MachineStatusProcessor processor;
    private final TimeProvider time;
    private final TelemetryBroadcastService broadcast;
    private final int batchSize;
    private final int maxBatches;
    private final long budgetNanos;
    private UUID cursor = START;

    StatusSweep(MachineStatusProcessor processor, TimeProvider time, TelemetryBroadcastService broadcast,
                @Value("${machine-status.sweep-batch-size:100}") int batchSize,
                @Value("${machine-status.sweep-max-batches:5}") int maxBatches,
                @Value("${machine-status.sweep-budget-ms:1000}") long budgetMs) {
        if (batchSize < 1 || batchSize > 1000 || maxBatches < 1 || maxBatches > 100
                || budgetMs < 1 || budgetMs > 60000) {
            throw new IllegalArgumentException("Invalid machine status sweep limits");
        }
        this.processor = processor;
        this.time = time;
        this.broadcast = broadcast;
        this.batchSize = batchSize;
        this.maxBatches = maxBatches;
        this.budgetNanos = TimeUnit.MILLISECONDS.toNanos(budgetMs);
    }

    @Scheduled(fixedDelayString = "${machine-status.sweep-ms:5000}")
    void sweep() {
        long start = System.nanoTime();
        for (int batch = 0; batch < maxBatches && System.nanoTime() - start < budgetNanos; batch++) {
            var ids = processor.due(cursor, batchSize);
            for (UUID id : ids) {
                try {
                    var update = processor.reconcileDue(id);
                    if (update != null) {
                        broadcast.broadcastStatus(update.machineId(), update.deviceId(), update.status());
                    }
                } catch (RuntimeException ex) {
                    log.error("BR05 reconciliation failed for device={}", id, ex);
                }
                // Resume after the last attempted row, never after an unprocessed page.
                cursor = id;
                if (System.nanoTime() - start >= budgetNanos) return;
            }
            if (ids.size() < batchSize) {
                cursor = START;
                return;
            }
        }
    }

    @Override
    public Health health() {
        var backlog = processor.backlog();
        long lag = backlog.oldest() == null ? 0
                : Math.max(0, Duration.between(backlog.oldest(), time.clock().instant()).toSeconds());
        return Health.status(lag >= 60 ? "DEGRADED" : "UP")
                .withDetail("pending", backlog.pending()).withDetail("oldestExpiryLagSeconds", lag).build();
    }
}

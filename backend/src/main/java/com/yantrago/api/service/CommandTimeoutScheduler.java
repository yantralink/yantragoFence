package com.yantrago.api.service;

import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.repository.CommandRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.domain.PageRequest;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.LocalDateTime;
import java.util.List;

/**
 * Closes commands the device never answered (Phase 1).
 *
 * Every command must reach a terminal status. An open command older than
 * command.timeout-seconds is transitioned to TIMEOUT through the shared
 * CommandResultProcessor, so a timeout produces exactly what a gateway-reported
 * failure produces: transition, attempt record, broadcast, notification or
 * schedule callback.
 *
 * Guard rails:
 *  - at most 200 commands per run, oldest first — a backlog drains over
 *    several runs instead of one giant transaction;
 *  - commands older than 24 hours are ignored, so a long outage cannot turn
 *    into a storm of stale "timed out" notifications when the service
 *    returns (the one-time V58 backfill handles the pre-Phase-1 residue);
 *  - each command is processed in its own transaction — one failure does not
 *    affect the others, and the row lock inside the processor decides the
 *    race against a device result arriving at the same moment.
 */
@Component
public class CommandTimeoutScheduler {

    private static final Logger log = LoggerFactory.getLogger(CommandTimeoutScheduler.class);

    private static final List<String> OPEN_STATUSES = List.of("PENDING", "QUEUED", "SENT", "ACK");
    private static final int BATCH_SIZE = 200;
    private static final long MAX_AGE_HOURS = 24;

    private final CommandRepository commandRepository;
    private final CommandResultProcessor commandResultProcessor;
    private final long timeoutSeconds;

    public CommandTimeoutScheduler(CommandRepository commandRepository,
                                   CommandResultProcessor commandResultProcessor,
                                   @Value("${command.timeout-seconds:60}") long timeoutSeconds) {
        this.commandRepository = commandRepository;
        this.commandResultProcessor = commandResultProcessor;
        this.timeoutSeconds = timeoutSeconds;
    }

    @Scheduled(fixedDelayString = "${command.timeout-check-interval-ms:10000}")
    public void closeExpiredCommands() {
        LocalDateTime now = LocalDateTime.now();
        LocalDateTime timeoutCutoff = now.minusSeconds(timeoutSeconds);
        LocalDateTime maxAgeCutoff = now.minusHours(MAX_AGE_HOURS);

        List<MachineCommand> expired = commandRepository
                .findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                        OPEN_STATUSES, maxAgeCutoff, timeoutCutoff, PageRequest.of(0, BATCH_SIZE));

        if (expired.isEmpty()) {
            return;
        }
        log.info("Timeout sweep: {} open command(s) older than {}s", expired.size(), timeoutSeconds);

        String error = "No response from device within " + timeoutSeconds + " seconds";
        for (MachineCommand command : expired) {
            try {
                commandResultProcessor.processResult(
                                command.getId(), "TIMEOUT", error, null,
                                Math.max(command.getAttemptCount(), 1))
                        .ifPresent(response ->
                                commandResultProcessor.applySideEffects(
                                        response, "TIMEOUT", Math.max(response.getAttemptCount(), 1), error));
            } catch (Exception e) {
                // One bad command must not stop the sweep; the row stays open
                // and is retried on the next run.
                log.error("Timeout sweep failed for commandId={}: {}", command.getId(), e.getMessage(), e);
            }
        }
    }
}

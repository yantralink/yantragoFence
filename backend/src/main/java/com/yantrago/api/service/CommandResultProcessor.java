package com.yantrago.api.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.model.CommandAttempt;
import com.yantrago.api.model.DeviceState;
import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.repository.CommandAttemptRepository;
import com.yantrago.api.repository.CommandRepository;
import com.yantrago.api.repository.DeviceStateRepository;
import com.yantrago.api.websocket.CommandBroadcastService;
import com.yantrago.shared.queue.AlertTransitionMessage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

/**
 * Shared command-result processing (Phase 1). One place that applies a result
 * — whether reported by the gateway through RabbitMQ or produced locally by
 * the timeout scheduler — so a timeout yields exactly what a device-reported
 * result yields: state transition, attempt record, live broadcast, and the
 * notification / schedule-callback side effects.
 *
 * Ordering tolerance: RabbitMQ does not guarantee the backend consumes
 * SENT/ACK/DONE in publish order, so strict progress ordering cannot be
 * enforced at the consumer (P2, Phase 0 finding). Rules applied here:
 *  - a result for a command already in a terminal state is stale: logged at
 *    INFO and dropped, never thrown — nothing is dead-lettered;
 *  - a progress update (QUEUED/SENT/ACK) that does not move the command
 *    forward is stale: logged and dropped the same way;
 *  - a terminal verdict (DONE/FAILED/TIMEOUT) is authoritative device
 *    evidence and is accepted from any non-terminal state.
 *
 * Concurrency: the command row is loaded with a pessimistic write lock and
 * the status is re-checked inside the lock, so when a device result and the
 * timeout scheduler race for the same command exactly one of them applies.
 */
@Service
public class CommandResultProcessor {

    private static final Logger log = LoggerFactory.getLogger(CommandResultProcessor.class);

    /** Forward-progress rank of the non-terminal states; terminal states share rank 4. */
    private static int rank(CommandStateMachine.CommandState state) {
        return switch (state) {
            case PENDING -> 0;
            case QUEUED -> 1;
            case SENT -> 2;
            case ACK -> 3;
            case DONE, FAILED, TIMEOUT -> 4;
        };
    }

    private final CommandRepository commandRepository;
    private final CommandAttemptRepository commandAttemptRepository;
    private final DeviceStateRepository deviceStateRepository;
    private final CommandStateMachine stateMachine;
    private final CommandBroadcastService commandBroadcastService;
    private final ScheduleExecutionService scheduleExecutionService;
    private final JdbcTemplate jdbcTemplate;
    private final ObjectMapper objectMapper;

    public CommandResultProcessor(CommandRepository commandRepository,
                                  CommandAttemptRepository commandAttemptRepository,
                                  DeviceStateRepository deviceStateRepository,
                                  CommandStateMachine stateMachine,
                                  CommandBroadcastService commandBroadcastService,
                                  ScheduleExecutionService scheduleExecutionService,
                                  JdbcTemplate jdbcTemplate,
                                  ObjectMapper objectMapper) {
        this.commandRepository = commandRepository;
        this.commandAttemptRepository = commandAttemptRepository;
        this.deviceStateRepository = deviceStateRepository;
        this.stateMachine = stateMachine;
        this.commandBroadcastService = commandBroadcastService;
        this.scheduleExecutionService = scheduleExecutionService;
        this.jdbcTemplate = jdbcTemplate;
        this.objectMapper = objectMapper;
    }

    /**
     * Applies a result to a command under a row lock and records the attempt,
     * in one transaction. Returns the updated command for the caller to run
     * side effects, or empty when the result was stale and nothing changed.
     *
     * @throws IllegalArgumentException when the command does not exist —
     *         the caller decides whether that is retryable (consumer: rethrow
     *         so the message is dead-lettered; scheduler: impossible).
     */
    @Transactional
    public Optional<CommandResponse> processResult(UUID commandId, String status, String error,
                                                   String fencingState, int attemptCount) {
        MachineCommand command = commandRepository.findByIdForUpdate(commandId)
                .orElseThrow(() -> new IllegalArgumentException("Command not found: " + commandId));

        CommandStateMachine.CommandState current = stateMachine.fromString(command.getStatus());
        CommandStateMachine.CommandState target = stateMachine.fromString(status);

        if (stateMachine.isTerminal(current)) {
            log.info("Late result for terminal command {} ({}): status={} — dropped, no state change",
                    commandId, current, target);
            return Optional.empty();
        }
        if (!stateMachine.canTransition(current, target) || rank(target) <= rank(current)) {
            // Stale progress update (e.g. SENT arriving after ACK). The
            // ordering guarantee above means a terminal target never lands
            // here — only progress updates can be stale.
            log.info("Stale result for command {} ({}): status={} — dropped, no state change",
                    commandId, current, target);
            return Optional.empty();
        }

        command.setStatus(target.name());
        if (error != null) {
            command.setLastError(error);
        }
        if (stateMachine.isTerminal(target)) {
            command.setCompletedAt(LocalDateTime.now());
        }
        command = commandRepository.save(command);
        updateConfirmedRelayState(command, target, fencingState);
        log.info("Command {} transitioned: {} → {}", commandId, current, target);

        if (attemptCount > 0) {
            recordAttempt(command, attemptCount, target.name(), error);
        }

        return Optional.of(toResponse(command));
    }

    /**
     * Runs the post-commit side effects of an applied result: live broadcast,
     * then the schedule callback or the generic notification. Never throws —
     * the command state is already committed and must not be affected.
     */
    public void applySideEffects(CommandResponse command, String status, int attemptCount, String error) {
        try {
            commandBroadcastService.broadcastCommandStatus(
                    command.getMachineId(), command.getId(), status, attemptCount, error);
        } catch (Exception e) {
            log.error("Failed to broadcast command status for commandId={}: {}",
                    command.getId(), e.getMessage(), e);
        }

        // Scheduled commands update their schedule_runs record and get
        // schedule-specific notifications from ScheduleExecutionService —
        // the generic MACHINE_ON/OFF/COMMAND_FAILED notifications are skipped
        // so users can distinguish scheduled from manual commands and so
        // failed retries don't push an alert per attempt.
        if (CommandService.SOURCE_SCHEDULE.equals(command.getSource())) {
            try {
                scheduleExecutionService.onScheduledCommandResult(command, status, error);
            } catch (Exception e) {
                log.error("Failed to update schedule run for commandId={}: {}",
                        command.getId(), e.getMessage(), e);
            }
        } else {
            try {
                generateCommandNotification(command, status, error);
            } catch (Exception e) {
                log.error("Failed to generate command notification for commandId={}: {}",
                        command.getId(), e.getMessage(), e);
            }
        }
    }

    /**
     * Records or updates the attempt row for this result (upsert on
     * command+attemptNumber, same semantics as the consumer had before).
     */
    private void recordAttempt(MachineCommand command, int attemptNumber, String status, String error) {
        UUID commandId = command.getId();
        LocalDateTime now = LocalDateTime.now();

        CommandAttempt attempt = commandAttemptRepository
                .findByCommandIdAndAttemptNumber(commandId, attemptNumber)
                .orElse(null);

        boolean terminal = "ACK".equals(status) || "DONE".equals(status)
                || "FAILED".equals(status) || "TIMEOUT".equals(status);

        if (attempt == null) {
            command.setAttemptCount(command.getAttemptCount() + 1);
            commandRepository.save(command);

            attempt = new CommandAttempt();
            attempt.setCommandId(commandId);
            attempt.setAttemptNumber(attemptNumber);
            attempt.setStatus(status);
            attempt.setError(error);
            if ("SENT".equals(status) || "QUEUED".equals(status)) {
                attempt.setSentAt(now);
            }
            if (terminal) {
                attempt.setAckedAt(now);
            }
            commandAttemptRepository.save(attempt);
            log.info("Recorded attempt {} for command {} status={}", attemptNumber, commandId, status);
        } else {
            attempt.setStatus(status);
            if (error != null) {
                attempt.setError(error);
            }
            if (terminal) {
                attempt.setAckedAt(now);
            }
            commandAttemptRepository.save(attempt);
            log.info("Updated attempt {} for command {} status={}", attemptNumber, commandId, status);
        }
    }

    private void updateConfirmedRelayState(MachineCommand command,
                                           CommandStateMachine.CommandState target,
                                           String fencingState) {
        if (target != CommandStateMachine.CommandState.DONE ||
                command.getDeviceId() == null || fencingState == null) {
            return;
        }

        DeviceState state = deviceStateRepository.findById(command.getDeviceId())
                .orElseGet(DeviceState::new);
        state.setDeviceId(command.getDeviceId());
        state.setOrganizationId(command.getOrganizationId());
        state.setOnline(true);
        state.setRelayState("ON".equals(fencingState) || "OFF".equals(fencingState)
                ? fencingState : "UNKNOWN");
        state.setLastSeenAt(LocalDateTime.now());
        deviceStateRepository.save(state);
    }

    /**
     * Writes an AlertTransitionMessage to the event_outbox for command lifecycle
     * transitions that should generate notifications (DONE, FAILED, TIMEOUT).
     * ACK produces no notification (Phase 0A). The notification pipeline
     * (OutboxPublisher → NotificationEventConsumer) creates the inbox items
     * and push jobs.
     */
    private void generateCommandNotification(CommandResponse command, String status, String error) {
        String alertType;
        String severity;
        String incidentState;
        String notificationMessage;

        switch (status) {
            case "DONE":
                if ("ON".equals(command.getCommandType())) {
                    alertType = "MACHINE_ON";
                } else if ("OFF".equals(command.getCommandType())) {
                    alertType = "MACHINE_OFF";
                } else {
                    log.info("DONE for unknown command type {} — no notification (commandId={})",
                            command.getCommandType(), command.getId());
                    return;
                }
                severity = "INFO";
                incidentState = "DONE";
                notificationMessage = String.format("Machine %s command completed",
                        command.getCommandType());
                break;
            case "FAILED":
                alertType = "COMMAND_FAILED";
                severity = "WARNING";
                incidentState = "FAILED";
                notificationMessage = error != null
                        ? String.format("Command %s failed: %s", command.getCommandType(), error)
                        : String.format("Command %s failed", command.getCommandType());
                break;
            case "TIMEOUT":
                alertType = "COMMAND_FAILED";
                severity = "WARNING";
                incidentState = "TIMEOUT";
                notificationMessage = error != null
                        ? String.format("Command %s timed out: %s", command.getCommandType(), error)
                        : String.format("Command %s timed out waiting for device response", command.getCommandType());
                break;
            default:
                // QUEUED, SENT, PENDING — no notification
                return;
        }

        try {
            writeCommandNotificationOutbox(command, alertType, severity, incidentState,
                    notificationMessage, error);
            log.info("Generated command notification: commandId={} alertType={} state={} machine={}",
                    command.getId(), alertType, incidentState, command.getMachineId());
        } catch (Exception e) {
            log.error("Failed to generate command notification for commandId={}: {}",
                    command.getId(), e.getMessage(), e);
        }
    }

    /**
     * Writes an AlertTransitionMessage to the event_outbox table.
     * The OutboxPublisher will publish it to the notification queue.
     */
    private void writeCommandNotificationOutbox(CommandResponse command,
                                                 String alertType,
                                                 String severity,
                                                 String incidentState,
                                                 String message,
                                                 String error) throws JsonProcessingException {
        UUID eventId = UUID.randomUUID();
        Instant occurredAt = Instant.now();

        AlertTransitionMessage transition = new AlertTransitionMessage();
        transition.setSchemaVersion(1);
        transition.setEventId(eventId);
        transition.setCorrelationId(command.getId()); // use command ID as correlation ID
        transition.setOccurredAt(occurredAt);
        transition.setAlertId(null); // command notifications have no alerts table row — leave null to satisfy FK
        transition.setOrganizationId(command.getOrganizationId());
        transition.setMachineId(command.getMachineId());
        transition.setDeviceId(command.getDeviceId());
        transition.setAlertType(alertType);
        transition.setSeverity(severity);
        transition.setIncidentState(incidentState);
        transition.setMessage(message);
        transition.setOccurrenceCount(1);

        String payload = objectMapper.writeValueAsString(transition);

        jdbcTemplate.update(
                "INSERT INTO event_outbox (organization_id, event_type, schema_version, " +
                        "aggregate_id, event_id, payload) VALUES (?, ?, ?, ?, ?, ?::jsonb)",
                command.getOrganizationId(),
                "ALERT_TRANSITION",
                1,
                command.getId(),
                eventId,
                payload
        );

        log.debug("Wrote command notification outbox event eventId={} commandId={} alertType={} state={}",
                eventId, command.getId(), alertType, incidentState);
    }

    private CommandResponse toResponse(MachineCommand c) {
        return new CommandResponse(
                c.getId(),
                c.getOrganizationId(),
                c.getMachineId(),
                c.getDeviceId(),
                c.getIssuedBy(),
                c.getCommandType(),
                c.getStatus(),
                c.getAttemptCount(),
                c.getMaxAttempts(),
                c.getLastError(),
                c.getCreatedAt(),
                c.getUpdatedAt(),
                c.getCompletedAt(),
                c.getSource(),
                c.getScheduleId()
        );
    }
}

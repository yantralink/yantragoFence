package com.yantrago.api.queue;

import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.service.CommandResultProcessor;
import com.yantrago.shared.queue.CommandResultMessage;
import com.yantrago.shared.queue.QueueNames;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.amqp.rabbit.annotation.RabbitListener;
import org.springframework.stereotype.Component;

import java.util.Optional;

/**
 * Consumes CommandResultMessage from the gateway — reports command lifecycle
 * state transitions (QUEUED, SENT, ACK, DONE, FAILED, TIMEOUT).
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until acknowledgement is received.
 * This consumer is where the ack/failed/timeout transitions are applied to the command record.
 *
 * Phase 1: all processing is delegated to CommandResultProcessor, shared with
 * the timeout scheduler. Results that arrive late (command already terminal)
 * or out of order (stale progress updates) are logged and acknowledged —
 * never thrown, never dead-lettered (P2). A result for a command that does
 * not exist at all is still rethrown: the publish is deferred to afterCommit,
 * so a missing row means a genuinely unknown command or a race the system
 * should retry through the dead-letter path.
 */
@Component
public class CommandResultConsumer {

    private static final Logger log = LoggerFactory.getLogger(CommandResultConsumer.class);

    private final CommandResultProcessor commandResultProcessor;

    public CommandResultConsumer(CommandResultProcessor commandResultProcessor) {
        this.commandResultProcessor = commandResultProcessor;
    }

    @RabbitListener(queues = QueueNames.COMMAND_RESULT_QUEUE)
    public void handleCommandResult(CommandResultMessage message) {
        log.info("Received command result: commandId={} status={} attemptCount={}",
                message.getCommandId(), message.getStatus(), message.getAttemptCount());

        Optional<CommandResponse> applied = commandResultProcessor.processResult(
                message.getCommandId(),
                message.getStatus(),
                message.getError(),
                message.getFencingState(),
                message.getAttemptCount()
        );

        // Empty = stale/late result, already logged inside the processor.
        // Nothing changed, so there is nothing to broadcast or notify.
        applied.ifPresent(response -> commandResultProcessor.applySideEffects(
                response, message.getStatus(), message.getAttemptCount(), message.getError()));
    }
}

package com.yantrago.api.queue;

import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.service.CommandResultProcessor;
import com.yantrago.shared.queue.CommandResultMessage;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Tests for CommandResultConsumer.
 *
 * Phase 1: the consumer is a thin adapter — all state machine, notification
 * and DLQ-tolerance logic lives in CommandResultProcessor (tested in
 * CommandResultProcessorTest). These tests pin the delegation contract:
 *  - an applied result triggers the side effects exactly once;
 *  - a stale/late result (empty return) is acknowledged quietly — never
 *    rethrown, never dead-lettered (P2);
 *  - a genuinely unknown command propagates the exception so the message
 *    is dead-lettered for investigation.
 */
class CommandResultConsumerTest {

    private CommandResultProcessor commandResultProcessor;
    private CommandResultConsumer consumer;

    private final UUID commandId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        commandResultProcessor = mock(CommandResultProcessor.class);
        consumer = new CommandResultConsumer(commandResultProcessor);
    }

    private CommandResultMessage resultMessage(String status, String error, int attemptCount) {
        CommandResultMessage msg = new CommandResultMessage();
        msg.setCommandId(commandId);
        msg.setStatus(status);
        msg.setError(error);
        msg.setAttemptCount(attemptCount);
        return msg;
    }

    private CommandResponse commandResponse() {
        return new CommandResponse(
                commandId, UUID.randomUUID(), UUID.randomUUID(), UUID.randomUUID(), UUID.randomUUID(),
                "ON", "DONE", 1, 3, null,
                LocalDateTime.now(), LocalDateTime.now(), LocalDateTime.now(),
                "MANUAL", null);
    }

    @Test
    @DisplayName("Applied result is delegated to the processor and side effects run once")
    void appliedResult_delegatesAndRunsSideEffects() {
        CommandResponse response = commandResponse();
        when(commandResultProcessor.processResult(eq(commandId), eq("DONE"), isNull(), isNull(), eq(1)))
                .thenReturn(Optional.of(response));

        consumer.handleCommandResult(resultMessage("DONE", null, 1));

        verify(commandResultProcessor).processResult(commandId, "DONE", null, null, 1);
        verify(commandResultProcessor).applySideEffects(response, "DONE", 1, null);
    }

    @Test
    @DisplayName("Stale/late result (empty return) is acknowledged quietly — no side effects, no throw")
    void staleResult_noSideEffectsNoThrow() {
        when(commandResultProcessor.processResult(any(), anyString(), any(), any(), anyInt()))
                .thenReturn(Optional.empty());

        assertDoesNotThrow(() -> consumer.handleCommandResult(resultMessage("DONE", null, 1)));

        verify(commandResultProcessor, never()).applySideEffects(any(), anyString(), anyInt(), any());
    }

    @Test
    @DisplayName("Unknown command propagates the exception so the message is dead-lettered")
    void unknownCommand_rethrowsForDlq() {
        when(commandResultProcessor.processResult(any(), anyString(), any(), any(), anyInt()))
                .thenThrow(new IllegalArgumentException("Command not found: " + commandId));

        assertThrows(IllegalArgumentException.class,
                () -> consumer.handleCommandResult(resultMessage("ACK", null, 1)));

        verify(commandResultProcessor, never()).applySideEffects(any(), anyString(), anyInt(), any());
    }

    @Test
    @DisplayName("Error text and fencing state are passed through to the processor")
    void passesErrorAndFencingStateThrough() {
        when(commandResultProcessor.processResult(any(), anyString(), any(), any(), anyInt()))
                .thenReturn(Optional.empty());
        CommandResultMessage msg = resultMessage("FAILED", "Device reported command failure: x", 2);
        msg.setFencingState("OFF");

        consumer.handleCommandResult(msg);

        verify(commandResultProcessor).processResult(commandId, "FAILED",
                "Device reported command failure: x", "OFF", 2);
    }
}

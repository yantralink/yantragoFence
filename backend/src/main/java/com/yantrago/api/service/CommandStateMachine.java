package com.yantrago.api.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import java.util.EnumMap;
import java.util.EnumSet;
import java.util.Map;
import java.util.Set;

/**
 * Command state machine: PENDING → QUEUED → SENT → ACK → DONE (or FAILED/TIMEOUT).
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until acknowledgement is received.
 * Per AGENTS.md rule 6: all commands must be auditable via machine_commands + command_attempts.
 *
 * Valid transitions:
 *   PENDING → QUEUED, SENT, FAILED, TIMEOUT
 *   QUEUED  → SENT, FAILED, TIMEOUT
 *   SENT    → ACK, FAILED, TIMEOUT
 *   ACK     → DONE, FAILED, TIMEOUT
 *   TIMEOUT → (terminal, treated as failure)
 *   DONE    → (terminal)
 *   FAILED  → (terminal)
 */
@Component
public class CommandStateMachine {

    private static final Logger log = LoggerFactory.getLogger(CommandStateMachine.class);

    public enum CommandState {
        PENDING, QUEUED, SENT, ACK, DONE, FAILED, TIMEOUT
    }

    private static final Map<CommandState, Set<CommandState>> TRANSITIONS;

    static {
        TRANSITIONS = new EnumMap<>(CommandState.class);
        // Terminal verdicts (DONE/FAILED/TIMEOUT) are accepted from every
        // non-terminal state: RabbitMQ does not guarantee the backend
        // processes SENT/ACK/DONE in publish order, and a device verdict is
        // authoritative evidence regardless of which progress updates
        // arrived before it (P2, Phase 0 finding — the SENT → DONE race
        // dead-lettered 32 real completions). Progress updates (QUEUED/SENT/
        // ACK) keep strict forward ordering; stale ones are dropped by the
        // result processor, not by the state machine.
        TRANSITIONS.put(CommandState.PENDING, EnumSet.of(CommandState.QUEUED, CommandState.SENT, CommandState.ACK,
                CommandState.DONE, CommandState.FAILED, CommandState.TIMEOUT));
        TRANSITIONS.put(CommandState.QUEUED, EnumSet.of(CommandState.SENT, CommandState.ACK,
                CommandState.DONE, CommandState.FAILED, CommandState.TIMEOUT));
        TRANSITIONS.put(CommandState.SENT, EnumSet.of(CommandState.ACK,
                CommandState.DONE, CommandState.FAILED, CommandState.TIMEOUT));
        TRANSITIONS.put(CommandState.ACK, EnumSet.of(CommandState.DONE, CommandState.FAILED, CommandState.TIMEOUT));
        TRANSITIONS.put(CommandState.DONE, EnumSet.noneOf(CommandState.class));
        TRANSITIONS.put(CommandState.FAILED, EnumSet.noneOf(CommandState.class));
        TRANSITIONS.put(CommandState.TIMEOUT, EnumSet.noneOf(CommandState.class));
    }

    /**
     * Validates that the transition from current state to target state is allowed.
     * @throws IllegalStateException if the transition is invalid
     */
    public void validateTransition(CommandState current, CommandState target) {
        Set<CommandState> allowed = TRANSITIONS.get(current);
        if (allowed == null || !allowed.contains(target)) {
            throw new IllegalStateException(
                    "Invalid command state transition: " + current + " → " + target);
        }
        log.debug("Command state transition: {} → {}", current, target);
    }

    /**
     * Returns true if the transition is valid.
     */
    public boolean canTransition(CommandState current, CommandState target) {
        Set<CommandState> allowed = TRANSITIONS.get(current);
        return allowed != null && allowed.contains(target);
    }

    /**
     * Returns true if the state is terminal (no further transitions).
     */
    public boolean isTerminal(CommandState state) {
        return state == CommandState.DONE || state == CommandState.FAILED || state == CommandState.TIMEOUT;
    }

    /**
     * Parses a string status into a CommandState enum.
     * @throws IllegalArgumentException if the status is not a valid state
     */
    public CommandState fromString(String status) {
        try {
            return CommandState.valueOf(status.toUpperCase());
        } catch (IllegalArgumentException e) {
            throw new IllegalArgumentException("Unknown command state: " + status);
        }
    }
}

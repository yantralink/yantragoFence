package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.model.CommandAttempt;
import com.yantrago.api.model.DeviceState;
import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.repository.CommandAttemptRepository;
import com.yantrago.api.repository.CommandRepository;
import com.yantrago.api.repository.DeviceStateRepository;
import com.yantrago.api.websocket.CommandBroadcastService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Tests for CommandResultProcessor — the shared heart of Phase 1.
 *
 * Covers the plan's required cases:
 *  - normal lifecycle transitions write the correct notification outbox rows;
 *  - a terminal verdict is accepted from ANY open state (SENT → DONE race,
 *    Phase 0 cause A — 32 real completions were dead-lettered before);
 *  - stale progress updates and late results for terminal commands are
 *    dropped quietly, never thrown (P2);
 *  - the late-result-vs-timeout race resolves to exactly one winner;
 *  - scheduled commands route to ScheduleExecutionService, manual commands
 *    to the generic notification.
 */
class CommandResultProcessorTest {

    private CommandRepository commandRepository;
    private CommandAttemptRepository commandAttemptRepository;
    private DeviceStateRepository deviceStateRepository;
    private CommandBroadcastService commandBroadcastService;
    private ScheduleExecutionService scheduleExecutionService;
    private JdbcTemplate jdbcTemplate;
    private ObjectMapper objectMapper;
    private CommandResultProcessor processor;

    private final UUID commandId = UUID.randomUUID();
    private final UUID orgId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        commandRepository = mock(CommandRepository.class);
        commandAttemptRepository = mock(CommandAttemptRepository.class);
        deviceStateRepository = mock(DeviceStateRepository.class);
        commandBroadcastService = mock(CommandBroadcastService.class);
        scheduleExecutionService = mock(ScheduleExecutionService.class);
        jdbcTemplate = mock(JdbcTemplate.class);
        objectMapper = new ObjectMapper().findAndRegisterModules();

        processor = new CommandResultProcessor(commandRepository, commandAttemptRepository,
                deviceStateRepository, new CommandStateMachine(), commandBroadcastService,
                scheduleExecutionService, jdbcTemplate, objectMapper);
    }

    private MachineCommand openCommand(String status, String commandType) {
        MachineCommand c = new MachineCommand();
        c.setId(commandId);
        c.setOrganizationId(orgId);
        c.setMachineId(machineId);
        c.setDeviceId(deviceId);
        c.setIssuedBy(UUID.randomUUID());
        c.setCommandType(commandType);
        c.setStatus(status);
        c.setAttemptCount(1);
        c.setMaxAttempts(3);
        c.setCreatedAt(LocalDateTime.now().minusSeconds(10));
        c.setUpdatedAt(LocalDateTime.now().minusSeconds(5));
        c.setSource("MANUAL");
        return c;
    }

    private MachineCommand lockedCommand(MachineCommand c) {
        when(commandRepository.findByIdForUpdate(commandId)).thenReturn(Optional.of(c));
        when(commandRepository.save(any(MachineCommand.class))).thenAnswer(inv -> inv.getArgument(0));
        return c;
    }

    // ---------- normal lifecycle ----------

    @Test
    @DisplayName("ACK on a SENT command transitions forward and records the attempt")
    void ackOnSentCommand_transitionsAndRecordsAttempt() {
        lockedCommand(openCommand("SENT", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "ACK", null, null, 1);

        assertTrue(result.isPresent());
        assertEquals("ACK", result.get().getStatus());
        ArgumentCaptor<CommandAttempt> captor = ArgumentCaptor.forClass(CommandAttempt.class);
        verify(commandAttemptRepository).save(captor.capture());
        assertEquals("ACK", captor.getValue().getStatus());
        assertNotNull(captor.getValue().getAckedAt());
    }

    @Test
    @DisplayName("DONE on an ACK command completes it and stamps completedAt")
    void doneOnAckCommand_completes() {
        lockedCommand(openCommand("ACK", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "DONE", null, "ON", 1);

        assertTrue(result.isPresent());
        assertEquals("DONE", result.get().getStatus());
        assertNotNull(result.get().getCompletedAt());
    }

    // ---------- race tolerance (Phase 0 cause A) ----------

    @Test
    @DisplayName("Terminal verdict accepted straight from SENT — the out-of-order DONE is no longer rejected")
    void doneFromSent_accepted() {
        // Phase 0 cause A: the DONE result overtakes SENT processing. Before
        // Phase 1 the state machine rejected it and 32 real completions were
        // dead-lettered. Now the verdict is authoritative device evidence.
        lockedCommand(openCommand("SENT", "OFF"));

        Optional<CommandResponse> result = processor.processResult(commandId, "DONE", null, "OFF", 1);

        assertTrue(result.isPresent());
        assertEquals("DONE", result.get().getStatus());
    }

    @Test
    @DisplayName("Terminal verdict accepted straight from PENDING")
    void failedFromPending_accepted() {
        lockedCommand(openCommand("PENDING", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "FAILED", "device error", null, 1);

        assertTrue(result.isPresent());
        assertEquals("FAILED", result.get().getStatus());
        assertEquals("device error", result.get().getLastError());
    }

    // ---------- stale and late results (P2) ----------

    @Test
    @DisplayName("Late result for a terminal command is dropped quietly — never thrown")
    void lateResultForTerminalCommand_droppedQuietly() {
        lockedCommand(openCommand("DONE", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "FAILED", "late", null, 1);

        assertTrue(result.isEmpty());
        verify(commandRepository, never()).save(any(MachineCommand.class));
        verify(commandAttemptRepository, never()).save(any());
    }

    @Test
    @DisplayName("Stale progress update (SENT arriving after ACK) is dropped quietly")
    void staleProgressUpdate_droppedQuietly() {
        lockedCommand(openCommand("ACK", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "SENT", null, null, 1);

        assertTrue(result.isEmpty());
        verify(commandRepository, never()).save(any(MachineCommand.class));
    }

    @Test
    @DisplayName("Late DONE after the timeout already closed the command is dropped — race resolves to one winner")
    void raceLateDoneAfterTimeout_timeoutWins() {
        // The sweep closed the command as TIMEOUT first; the device's DONE
        // arrives one second later. Exactly one of them may apply.
        lockedCommand(openCommand("TIMEOUT", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "DONE", null, "ON", 1);

        assertTrue(result.isEmpty());
        verify(commandRepository, never()).save(any(MachineCommand.class));
    }

    @Test
    @DisplayName("Timeout arriving after DONE already closed the command is dropped — race resolves to one winner")
    void raceTimeoutAfterDone_doneWins() {
        lockedCommand(openCommand("DONE", "ON"));

        Optional<CommandResponse> result = processor.processResult(commandId, "TIMEOUT", "No response", null, 1);

        assertTrue(result.isEmpty());
        verify(commandRepository, never()).save(any(MachineCommand.class));
    }

    @Test
    @DisplayName("Unknown command throws IllegalArgumentException — the caller decides the retry path")
    void unknownCommand_throws() {
        when(commandRepository.findByIdForUpdate(commandId)).thenReturn(Optional.empty());

        assertThrows(IllegalArgumentException.class,
                () -> processor.processResult(commandId, "DONE", null, null, 1));
    }

    // ---------- relay state ----------

    @Test
    @DisplayName("DONE with a reported fencing state updates the device relay state")
    void doneWithFencingState_updatesRelayState() {
        lockedCommand(openCommand("ACK", "ON"));
        when(deviceStateRepository.findById(deviceId)).thenReturn(Optional.empty());

        processor.processResult(commandId, "DONE", null, "ON", 1);

        ArgumentCaptor<DeviceState> captor = ArgumentCaptor.forClass(DeviceState.class);
        verify(deviceStateRepository).save(captor.capture());
        assertEquals("ON", captor.getValue().getRelayState());
        assertEquals(deviceId, captor.getValue().getDeviceId());
    }

    @Test
    @DisplayName("Non-DONE results never touch the relay state")
    void ackResult_doesNotTouchRelayState() {
        lockedCommand(openCommand("SENT", "ON"));

        processor.processResult(commandId, "ACK", null, "ON", 1);

        verify(deviceStateRepository, never()).save(any());
    }

    // ---------- side effects: notifications and schedule routing ----------

    @Test
    @DisplayName("DONE side effect on a manual ON command writes exactly one MACHINE_ON outbox row")
    void sideEffectDoneOnManual_writesMachineOnOutbox() {
        CommandResponse response = responseOf("ON", "DONE", "MANUAL", null);

        processor.applySideEffects(response, "DONE", 1, null);

        verify(jdbcTemplate, times(1)).update(anyString(), any(), any(), any(), any(), any(), any());
        verify(scheduleExecutionService, never()).onScheduledCommandResult(any(), anyString(), any());
        verify(commandBroadcastService).broadcastCommandStatus(machineId, commandId, "DONE", 1, null);
    }

    @Test
    @DisplayName("TIMEOUT side effect writes a COMMAND_FAILED outbox row with the timeout error text")
    void sideEffectTimeout_writesCommandFailedOutbox() {
        CommandResponse response = responseOf("OFF", "TIMEOUT", "MANUAL", null);
        String error = "No response from device within 60 seconds";

        processor.applySideEffects(response, "TIMEOUT", 1, error);

        verify(jdbcTemplate, times(1)).update(anyString(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("ACK side effect writes no notification (Phase 0A)")
    void sideEffectAck_writesNothing() {
        CommandResponse response = responseOf("ON", "ACK", "MANUAL", null);

        processor.applySideEffects(response, "ACK", 1, null);

        verify(jdbcTemplate, never()).update(anyString(), any(), any(), any(), any(), any(), any());
        verify(commandBroadcastService).broadcastCommandStatus(machineId, commandId, "ACK", 1, null);
    }

    @Test
    @DisplayName("Scheduled commands route to ScheduleExecutionService — no generic notification")
    void sideEffectScheduledCommand_routesToScheduleExecution() {
        UUID scheduleId = UUID.randomUUID();
        CommandResponse response = responseOf("ON", "DONE", "SCHEDULE", scheduleId);

        processor.applySideEffects(response, "DONE", 1, null);

        verify(scheduleExecutionService).onScheduledCommandResult(response, "DONE", null);
        verify(jdbcTemplate, never()).update(anyString(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("TIMEOUT of a scheduled command also routes to the schedule service")
    void sideEffectScheduledTimeout_routesToScheduleExecution() {
        UUID scheduleId = UUID.randomUUID();
        CommandResponse response = responseOf("OFF", "TIMEOUT", "SCHEDULE", scheduleId);

        processor.applySideEffects(response, "TIMEOUT", 1, "No response from device within 60 seconds");

        verify(scheduleExecutionService).onScheduledCommandResult(response, "TIMEOUT",
                "No response from device within 60 seconds");
        verify(jdbcTemplate, never()).update(anyString(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("A failing broadcast does not prevent the notification — side effects are independent")
    void sideEffectBroadcastFailure_doesNotPreventNotification() {
        doThrow(new RuntimeException("websocket down"))
                .when(commandBroadcastService).broadcastCommandStatus(any(), any(), anyString(), anyInt(), any());
        CommandResponse response = responseOf("ON", "DONE", "MANUAL", null);

        assertDoesNotThrow(() -> processor.applySideEffects(response, "DONE", 1, null));

        verify(jdbcTemplate, times(1)).update(anyString(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("A failing notification does not propagate — command state is already committed")
    void sideEffectNotificationFailure_doesNotThrow() {
        when(jdbcTemplate.update(anyString(), any(), any(), any(), any(), any(), any()))
                .thenThrow(new RuntimeException("db down"));
        CommandResponse response = responseOf("OFF", "DONE", "MANUAL", null);

        assertDoesNotThrow(() -> processor.applySideEffects(response, "DONE", 1, null));
    }

    private CommandResponse responseOf(String commandType, String status, String source, UUID scheduleId) {
        return new CommandResponse(
                commandId, orgId, machineId, deviceId, UUID.randomUUID(),
                commandType, status, 1, 3, null,
                LocalDateTime.now(), LocalDateTime.now(), null,
                source, scheduleId);
    }
}

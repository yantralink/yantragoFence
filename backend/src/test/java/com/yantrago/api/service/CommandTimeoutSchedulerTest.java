package com.yantrago.api.service;

import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.repository.CommandRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.domain.Pageable;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Tests for CommandTimeoutScheduler — the sweep that closes commands the
 * device never answered (Phase 1).
 *
 * Pins the guard rails from the plan:
 *  - expired open commands are closed as TIMEOUT through the shared
 *    processor, with the spec error text;
 *  - side effects (broadcast, notification / schedule callback) run for
 *    each command that actually transitioned;
 *  - the sweep query is bounded: oldest first, max 200 per run, and the
 *    24-hour backstop so a long outage cannot become a notification storm;
 *  - one bad command does not stop the sweep.
 */
class CommandTimeoutSchedulerTest {

    private static final long TIMEOUT_SECONDS = 60;

    private CommandRepository commandRepository;
    private CommandResultProcessor commandResultProcessor;
    private CommandTimeoutScheduler scheduler;

    @BeforeEach
    void setUp() {
        commandRepository = mock(CommandRepository.class);
        commandResultProcessor = mock(CommandResultProcessor.class);
        scheduler = new CommandTimeoutScheduler(commandRepository, commandResultProcessor, TIMEOUT_SECONDS);
    }

    private MachineCommand expiredCommand() {
        MachineCommand c = new MachineCommand();
        c.setId(UUID.randomUUID());
        c.setOrganizationId(UUID.randomUUID());
        c.setMachineId(UUID.randomUUID());
        c.setDeviceId(UUID.randomUUID());
        c.setCommandType("ON");
        c.setStatus("SENT");
        c.setAttemptCount(1);
        c.setMaxAttempts(3);
        c.setCreatedAt(LocalDateTime.now().minusSeconds(120));
        c.setSource("MANUAL");
        return c;
    }

    private CommandResponse responseOf(MachineCommand c) {
        return new CommandResponse(
                c.getId(), c.getOrganizationId(), c.getMachineId(), c.getDeviceId(), UUID.randomUUID(),
                c.getCommandType(), "TIMEOUT", 1, 3, "No response from device within 60 seconds",
                c.getCreatedAt(), LocalDateTime.now(), LocalDateTime.now(),
                "MANUAL", null);
    }

    @Test
    @DisplayName("Expired open commands are closed as TIMEOUT through the processor with the spec error text")
    void sweep_closesExpiredCommandsAsTimeout() {
        MachineCommand c = expiredCommand();
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of(c));
        when(commandResultProcessor.processResult(eq(c.getId()), eq("TIMEOUT"), anyString(), isNull(), anyInt()))
                .thenReturn(Optional.of(responseOf(c)));

        scheduler.closeExpiredCommands();

        String expectedError = "No response from device within 60 seconds";
        verify(commandResultProcessor).processResult(c.getId(), "TIMEOUT", expectedError, null, 1);
        verify(commandResultProcessor).applySideEffects(any(), eq("TIMEOUT"), anyInt(), eq(expectedError));
    }

    @Test
    @DisplayName("No expired commands — nothing happens")
    void sweep_noExpiredCommands_doesNothing() {
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of());

        scheduler.closeExpiredCommands();

        verify(commandResultProcessor, never()).processResult(any(), anyString(), any(), any(), anyInt());
    }

    @Test
    @DisplayName("The sweep query is bounded: open statuses only, oldest first, max 200, 24h backstop")
    void sweep_queryIsBounded() {
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of());

        scheduler.closeExpiredCommands();

        ArgumentCaptor<List<String>> statuses = ArgumentCaptor.forClass(List.class);
        ArgumentCaptor<LocalDateTime> from = ArgumentCaptor.forClass(LocalDateTime.class);
        ArgumentCaptor<LocalDateTime> to = ArgumentCaptor.forClass(LocalDateTime.class);
        ArgumentCaptor<Pageable> pageable = ArgumentCaptor.forClass(Pageable.class);
        verify(commandRepository).findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                statuses.capture(), from.capture(), to.capture(), pageable.capture());

        assertEquals(List.of("PENDING", "QUEUED", "SENT", "ACK"), statuses.getValue());
        assertEquals(200, pageable.getValue().getPageSize());
        assertEquals(0, pageable.getValue().getPageNumber());
        // Window: from ≈ now-24h, to ≈ now-60s. Allowing a few seconds of
        // test execution slack on both sides.
        LocalDateTime now = LocalDateTime.now();
        assertTrue(from.getValue().isAfter(now.minusHours(24).minusSeconds(5)));
        assertTrue(from.getValue().isBefore(now.minusHours(24).plusSeconds(5)));
        assertTrue(to.getValue().isAfter(now.minusSeconds(TIMEOUT_SECONDS).minusSeconds(5)));
        assertTrue(to.getValue().isBefore(now.minusSeconds(TIMEOUT_SECONDS).plusSeconds(5)));
    }

    @Test
    @DisplayName("One failing command does not stop the sweep — the rest still close")
    void sweep_oneFailureDoesNotStopOthers() {
        MachineCommand bad = expiredCommand();
        MachineCommand good = expiredCommand();
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of(bad, good));
        when(commandResultProcessor.processResult(eq(bad.getId()), anyString(), anyString(), isNull(), anyInt()))
                .thenThrow(new RuntimeException("db error"));
        when(commandResultProcessor.processResult(eq(good.getId()), anyString(), anyString(), isNull(), anyInt()))
                .thenReturn(Optional.of(responseOf(good)));

        scheduler.closeExpiredCommands();

        verify(commandResultProcessor).processResult(eq(good.getId()), eq("TIMEOUT"), anyString(), isNull(), anyInt());
    }

    @Test
    @DisplayName("A command already closed by a racing device result gets no side effects")
    void sweep_staleResultProducesNoSideEffects() {
        // The device result won the race inside the processor: empty return.
        MachineCommand c = expiredCommand();
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of(c));
        when(commandResultProcessor.processResult(eq(c.getId()), anyString(), anyString(), isNull(), anyInt()))
                .thenReturn(Optional.empty());

        scheduler.closeExpiredCommands();

        verify(commandResultProcessor, never()).applySideEffects(any(), anyString(), anyInt(), any());
    }

    @Test
    @DisplayName("Attempt count passed to the processor is at least 1 even for never-attempted commands")
    void sweep_attemptCountAtLeastOne() {
        MachineCommand c = expiredCommand();
        c.setAttemptCount(0);
        when(commandRepository.findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
                anyList(), any(), any(), any(Pageable.class))).thenReturn(List.of(c));
        when(commandResultProcessor.processResult(eq(c.getId()), anyString(), anyString(), isNull(), anyInt()))
                .thenReturn(Optional.empty());

        scheduler.closeExpiredCommands();

        verify(commandResultProcessor).processResult(eq(c.getId()), eq("TIMEOUT"), anyString(), isNull(), eq(1));
    }
}

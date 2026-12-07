package com.yantrago.api.service;

import com.yantrago.api.dto.command.CommandRequest;
import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.dto.command.CommandStatusDto;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.queue.CommandProducer;
import com.yantrago.api.repository.CommandRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

/**
 * Unit tests for CommandService.
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until acknowledgement is received.
 * Per AGENTS.md rule 6: all commands must be auditable via machine_commands + command_attempts.
 * Per AGENTS.md rule 7: organization_id from JWT, never from request body.
 */
class CommandServiceTest {

    private CommandRepository commandRepository;
    private MachineRepository machineRepository;
    private DeviceRepository deviceRepository;
    private OwnerContextService ownerContextService;
    private TenantGuard tenantGuard;
    private MachineAccessPolicy machineAccessPolicy;
    private PermissionEvaluator permissionEvaluator;
    private CommandProducer commandProducer;
    private CommandService commandService;

    private final UUID orgId = UUID.randomUUID();
    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final UUID userId = UUID.randomUUID();
    private final UUID commandId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        commandRepository = mock(CommandRepository.class);
        machineRepository = mock(MachineRepository.class);
        deviceRepository = mock(DeviceRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        tenantGuard = mock(TenantGuard.class);
        machineAccessPolicy = mock(MachineAccessPolicy.class);
        permissionEvaluator = mock(PermissionEvaluator.class);
        commandProducer = mock(CommandProducer.class);

        commandService = new CommandService(
                commandRepository, machineRepository, deviceRepository,
                ownerContextService, tenantGuard, machineAccessPolicy,
                permissionEvaluator, commandProducer
        );
    }

    @Test
    @DisplayName("createCommand should create command in PENDING state and publish to RabbitMQ")
    void createCommand_shouldCreatePendingAndPublish() {
        when(ownerContextService.getOrganizationId()).thenReturn(orgId);
        when(permissionEvaluator.getCurrentUserId()).thenReturn(userId);

        Machine machine = new Machine();
        machine.setId(machineId);
        machine.setOrganizationId(orgId);
        machine.setSerialNumber("IMEI123456");
        when(machineAccessPolicy.loadAndValidate(machineId)).thenReturn(machine);
        when(machineRepository.findById(machineId)).thenReturn(Optional.of(machine));
        com.yantrago.api.model.Device device = new com.yantrago.api.model.Device();
        device.setId(UUID.randomUUID());
        device.setOrganizationId(orgId);
        device.setImei("IMEI123456");
        device.setMachineId(machineId);
        when(deviceRepository.findByMachineId(machineId))
                .thenReturn(Optional.of(device));

        MachineCommand savedCommand = new MachineCommand();
        savedCommand.setId(commandId);
        savedCommand.setOrganizationId(orgId);
        savedCommand.setMachineId(machineId);
        savedCommand.setCommandType("ON");
        savedCommand.setStatus("PENDING");
        savedCommand.setAttemptCount(0);
        savedCommand.setMaxAttempts(3);
        savedCommand.setCreatedAt(LocalDateTime.now());
        when(commandRepository.saveAndFlush(any(MachineCommand.class))).thenReturn(savedCommand);

        CommandRequest request = new CommandRequest();
        request.setMachineId(machineId);
        request.setCommandType("ON");

        // createCommand defers the RabbitMQ publish to afterCommit (race fix
        // e4ab60e) — simulate the transaction boundary in the unit test.
        TransactionSynchronizationManager.initSynchronization();
        CommandResponse response;
        try {
            response = commandService.createCommand(request);
            for (TransactionSynchronization sync : TransactionSynchronizationManager.getSynchronizations()) {
                sync.afterCommit();
            }
        } finally {
            TransactionSynchronizationManager.clearSynchronization();
        }

        assertEquals(commandId, response.getId());
        assertEquals("PENDING", response.getStatus());
        assertEquals("ON", response.getCommandType());
        assertEquals(0, response.getAttemptCount());
        assertEquals(3, response.getMaxAttempts());

        // Verify command was published to RabbitMQ
        verify(commandProducer).sendCommand(commandId, machineId, "IMEI123456", "ON");
    }

    @Test
    @DisplayName("createCommand should throw when machine not found")
    void createCommand_shouldThrowWhenMachineNotFound() {
        when(ownerContextService.getOrganizationId()).thenReturn(orgId);
        when(permissionEvaluator.getCurrentUserId()).thenReturn(userId);
        // SEC-02: MachineAccessPolicy throws IllegalArgumentException when machine not found
        when(machineAccessPolicy.loadAndValidate(machineId))
                .thenThrow(new IllegalArgumentException("Machine not found: " + machineId));

        CommandRequest request = new CommandRequest();
        request.setMachineId(machineId);
        request.setCommandType("ON");

        assertThrows(IllegalArgumentException.class, () -> commandService.createCommand(request));
        verify(commandProducer, never()).sendCommand(any(), any(), any(), any());
    }

    @Test
    @DisplayName("createCommand should validate tenant access on machine")
    void createCommand_shouldValidateTenantAccess() {
        when(ownerContextService.getOrganizationId()).thenReturn(orgId);
        when(permissionEvaluator.getCurrentUserId()).thenReturn(userId);

        Machine machine = new Machine();
        machine.setId(machineId);
        machine.setOrganizationId(orgId);
        machine.setSerialNumber("IMEI123");
        when(machineAccessPolicy.loadAndValidate(machineId)).thenReturn(machine);
        when(machineRepository.findById(machineId)).thenReturn(Optional.of(machine));
        com.yantrago.api.model.Device device2 = new com.yantrago.api.model.Device();
        device2.setId(UUID.randomUUID());
        device2.setOrganizationId(orgId);
        device2.setImei("IMEI123");
        device2.setMachineId(machineId);
        when(deviceRepository.findByMachineId(machineId))
                .thenReturn(Optional.of(device2));

        MachineCommand saved = new MachineCommand();
        saved.setId(commandId);
        saved.setOrganizationId(orgId);
        saved.setMachineId(machineId);
        saved.setCommandType("ON");
        saved.setStatus("PENDING");
        saved.setAttemptCount(0);
        saved.setMaxAttempts(3);
        saved.setCreatedAt(LocalDateTime.now());
        when(commandRepository.saveAndFlush(any())).thenReturn(saved);

        CommandRequest request = new CommandRequest();
        request.setMachineId(machineId);
        request.setCommandType("ON");

        // createCommand defers the RabbitMQ publish to afterCommit (race fix
        // e4ab60e) — simulate the transaction boundary in the unit test.
        TransactionSynchronizationManager.initSynchronization();
        try {
            commandService.createCommand(request);
        } finally {
            TransactionSynchronizationManager.clearSynchronization();
        }

        // SEC-02: machine access is now validated via MachineAccessPolicy
        verify(machineAccessPolicy).loadAndValidate(machineId);
    }

    @Test
    @DisplayName("getCommand should throw when command not found")
    void getCommand_shouldThrowWhenNotFound() {
        when(commandRepository.findById(commandId)).thenReturn(Optional.empty());

        assertThrows(IllegalArgumentException.class, () -> commandService.getCommand(commandId));
    }

    @Test
    @DisplayName("getCommand should validate tenant access")
    void getCommand_shouldValidateTenantAccess() {
        MachineCommand command = new MachineCommand();
        command.setId(commandId);
        command.setOrganizationId(orgId);
        command.setMachineId(machineId);
        command.setCommandType("ON");
        command.setStatus("PENDING");
        command.setAttemptCount(0);
        command.setMaxAttempts(3);
        command.setCreatedAt(LocalDateTime.now());
        when(commandRepository.findById(commandId)).thenReturn(Optional.of(command));

        commandService.getCommand(commandId);

        verify(tenantGuard).validateTenantAccess(orgId);
    }

    @Test
    @DisplayName("getCommandStatus should return lightweight status")
    void getCommandStatus_shouldReturnStatus() {
        MachineCommand command = new MachineCommand();
        command.setId(commandId);
        command.setOrganizationId(orgId);
        command.setMachineId(machineId);
        command.setStatus("SENT");
        command.setAttemptCount(1);
        command.setMaxAttempts(3);
        command.setCreatedAt(LocalDateTime.now());
        when(commandRepository.findById(commandId)).thenReturn(Optional.of(command));

        CommandStatusDto status = commandService.getCommandStatus(commandId);

        assertEquals(commandId, status.getId());
        assertEquals("SENT", status.getStatus());
        assertEquals(1, status.getAttemptCount());
        assertEquals(3, status.getMaxAttempts());
    }

    // ---- Phase 2: one open command per machine ----

    private Machine machineWithDevice() {
        Machine machine = new Machine();
        machine.setId(machineId);
        machine.setOrganizationId(orgId);
        com.yantrago.api.model.Device device = new com.yantrago.api.model.Device();
        device.setId(UUID.randomUUID());
        device.setOrganizationId(orgId);
        device.setImei("IMEI123456");
        device.setMachineId(machineId);
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.of(device));
        return machine;
    }

    @Test
    @DisplayName("dispatch should refuse a second command while one is open")
    void dispatch_shouldRefuseWhenCommandOpen() {
        Machine machine = machineWithDevice();
        when(commandRepository.existsByMachineIdAndStatusIn(eq(machineId), anyList()))
                .thenReturn(true);

        assertThrows(com.yantrago.api.exception.CommandInProgressException.class,
                () -> commandService.dispatch(machine, "ON", userId, CommandService.SOURCE_USER, null));
        verify(commandRepository, never()).saveAndFlush(any());
    }

    @Test
    @DisplayName("dispatch should accept once no command is open")
    void dispatch_shouldAcceptWhenNoCommandOpen() {
        Machine machine = machineWithDevice();
        when(commandRepository.existsByMachineIdAndStatusIn(eq(machineId), anyList()))
                .thenReturn(false);
        MachineCommand saved = new MachineCommand();
        saved.setId(commandId);
        saved.setMachineId(machineId);
        saved.setStatus("PENDING");
        when(commandRepository.saveAndFlush(any())).thenReturn(saved);

        MachineCommand result;
        TransactionSynchronizationManager.initSynchronization();
        try {
            result = commandService.dispatch(machine, "ON", userId, CommandService.SOURCE_USER, null);
        } finally {
            TransactionSynchronizationManager.clearSynchronization();
        }

        assertEquals(commandId, result.getId());
    }

    @Test
    @DisplayName("dispatch should map the unique-index violation to CommandInProgressException")
    void dispatch_shouldMapUniqueViolationToCommandInProgress() {
        // Two concurrent dispatches both pass the exists-check; the loser's
        // flush hits uq_machine_commands_one_open. The violation must surface
        // as the same refusal, not a raw 500.
        Machine machine = machineWithDevice();
        when(commandRepository.existsByMachineIdAndStatusIn(eq(machineId), anyList()))
                .thenReturn(false);
        when(commandRepository.saveAndFlush(any()))
                .thenThrow(new org.springframework.dao.DataIntegrityViolationException(
                        "duplicate key value violates unique constraint \"uq_machine_commands_one_open\""));

        assertThrows(com.yantrago.api.exception.CommandInProgressException.class,
                () -> commandService.dispatch(machine, "OFF", userId, CommandService.SOURCE_USER, null));
    }

    @Test
    @DisplayName("dispatch should NOT misreport unrelated integrity violations as machine-busy")
    void dispatch_shouldRethrowUnrelatedIntegrityViolation() {
        // A foreign-key or not-null violation is a real server error, not a
        // busy machine — it must propagate unchanged, not become a 409.
        Machine machine = machineWithDevice();
        when(commandRepository.existsByMachineIdAndStatusIn(eq(machineId), anyList()))
                .thenReturn(false);
        org.springframework.dao.DataIntegrityViolationException unrelated =
                new org.springframework.dao.DataIntegrityViolationException(
                        "null value in column \"organization_id\" violates not-null constraint");
        when(commandRepository.saveAndFlush(any())).thenThrow(unrelated);

        org.springframework.dao.DataIntegrityViolationException thrown = assertThrows(
                org.springframework.dao.DataIntegrityViolationException.class,
                () -> commandService.dispatch(machine, "ON", userId, CommandService.SOURCE_USER, null));
        assertSame(unrelated, thrown);
    }

    @Test
    @DisplayName("two concurrent dispatches — exactly one is created")
    void dispatch_concurrent_exactlyOneCreated() throws Exception {
        // Simulates the race honestly: both threads pass the exists-check,
        // the first flush succeeds, the second hits the unique index — which
        // is exactly what Postgres guarantees in production.
        Machine machine = machineWithDevice();
        when(commandRepository.existsByMachineIdAndStatusIn(eq(machineId), anyList()))
                .thenReturn(false);
        MachineCommand saved = new MachineCommand();
        saved.setId(commandId);
        saved.setMachineId(machineId);
        java.util.concurrent.atomic.AtomicInteger flushes = new java.util.concurrent.atomic.AtomicInteger();
        when(commandRepository.saveAndFlush(any())).thenAnswer(inv -> {
            if (flushes.incrementAndGet() == 1) {
                return saved;
            }
            throw new org.springframework.dao.DataIntegrityViolationException("uq_machine_commands_one_open");
        });

        int threads = 8;
        java.util.concurrent.ExecutorService pool = java.util.concurrent.Executors.newFixedThreadPool(threads);
        java.util.concurrent.atomic.AtomicInteger created = new java.util.concurrent.atomic.AtomicInteger();
        java.util.concurrent.atomic.AtomicInteger refused = new java.util.concurrent.atomic.AtomicInteger();
        java.util.List<java.util.concurrent.Future<?>> futures = new java.util.ArrayList<>();
        for (int i = 0; i < threads; i++) {
            futures.add(pool.submit(() -> {
                // dispatch registers an afterCommit synchronization — each
                // test thread simulates its own transaction boundary.
                TransactionSynchronizationManager.initSynchronization();
                try {
                    commandService.dispatch(machine, "ON", userId, CommandService.SOURCE_USER, null);
                    created.incrementAndGet();
                } catch (com.yantrago.api.exception.CommandInProgressException e) {
                    refused.incrementAndGet();
                } finally {
                    TransactionSynchronizationManager.clearSynchronization();
                }
            }));
        }
        for (java.util.concurrent.Future<?> f : futures) {
            f.get();
        }
        pool.shutdown();

        assertEquals(1, created.get(), "exactly one command may be created");
        assertEquals(threads - 1, refused.get(), "all others must be refused");
    }

}

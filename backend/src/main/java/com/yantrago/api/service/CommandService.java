package com.yantrago.api.service;

import com.yantrago.api.dto.command.CommandRequest;
import com.yantrago.api.exception.CommandInProgressException;
import com.yantrago.api.dto.command.CommandResponse;
import com.yantrago.api.dto.command.CommandStatusDto;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineCommand;
import com.yantrago.api.queue.CommandProducer;
import com.yantrago.api.repository.CommandRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.security.MachineAccessPolicy;
import com.yantrago.api.security.PermissionEvaluator;
import com.yantrago.api.security.TenantGuard;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.util.UUID;

/**
 * Command lifecycle service.
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until acknowledgement is received.
 * Per AGENTS.md rule 6: all commands must be auditable via machine_commands + command_attempts.
 *
 * Commands are created in PENDING state, transitioned through the state machine,
 * and every attempt is recorded in command_attempts.
 */
@Service
public class CommandService {

    private static final Logger log = LoggerFactory.getLogger(CommandService.class);

    /** Open statuses for the one-open-command rule — mirrors the partial
     * unique index uq_machine_commands_one_open (Phase 2). */
    public static final java.util.List<String> OPEN_STATUSES =
            java.util.List.of("PENDING", "QUEUED", "SENT", "ACK");

    /** Command origin values stored in machine_commands.source. */
    public static final String SOURCE_USER = "USER";
    public static final String SOURCE_SCHEDULE = "SCHEDULE";

    private final CommandRepository commandRepository;
    private final MachineRepository machineRepository;
    private final DeviceRepository deviceRepository;
    private final OwnerContextService ownerContextService;
    private final TenantGuard tenantGuard;
    private final MachineAccessPolicy machineAccessPolicy;
    private final PermissionEvaluator permissionEvaluator;
    private final CommandProducer commandProducer;

    public CommandService(CommandRepository commandRepository,
                          MachineRepository machineRepository,
                          DeviceRepository deviceRepository,
                          OwnerContextService ownerContextService,
                          TenantGuard tenantGuard,
                          MachineAccessPolicy machineAccessPolicy,
                          PermissionEvaluator permissionEvaluator,
                          CommandProducer commandProducer) {
        this.commandRepository = commandRepository;
        this.machineRepository = machineRepository;
        this.deviceRepository = deviceRepository;
        this.ownerContextService = ownerContextService;
        this.tenantGuard = tenantGuard;
        this.machineAccessPolicy = machineAccessPolicy;
        this.permissionEvaluator = permissionEvaluator;
        this.commandProducer = commandProducer;
    }

    @Transactional
    public CommandResponse createCommand(CommandRequest request) {
        UUID issuedBy = permissionEvaluator.getCurrentUserId();

        // SEC-02: validate machine access — org + customer assignment.
        // Previously only checked org membership, so a customer could send
        // commands to any machine in their organization.
        Machine machine = machineAccessPolicy.loadAndValidate(request.getMachineId());

        // Normalize command type: FENCING_ON -> ON, FENCING_OFF -> OFF
        String commandType = request.getCommandType();
        if ("FENCING_ON".equals(commandType)) commandType = "ON";
        if ("FENCING_OFF".equals(commandType)) commandType = "OFF";

        MachineCommand command = dispatch(machine, commandType, issuedBy, SOURCE_USER, null);
        return toResponse(command);
    }

    /**
     * Shared command dispatch — creates the audited machine_commands row and
     * schedules the RabbitMQ publish after the surrounding transaction commits.
     *
     * Called by createCommand (source='USER') and ScheduleExecutionService
     * (source='SCHEDULE'). organization_id is taken from the validated Machine
     * entity — for the REST path it equals the JWT tenant; for the scheduler
     * path (no HTTP context) it is the tenant recorded when the schedule was
     * created. Never trusted from a request body (rules 7, 8).
     *
     * Per AGENTS.md rule 5: never assume success until ack is received.
     * Per AGENTS.md rule 6: all commands auditable via machine_commands.
     *
     * Must be called inside an active transaction — the publish is deferred
     * to afterCommit (see e4ab60e race fix).
     */
    @Transactional
    public MachineCommand dispatch(Machine machine, String commandType, UUID issuedBy,
                                   String source, UUID scheduleId) {
        // Find device bound to this machine via devices.machine_id (not serial_number)
        Device device = deviceRepository.findByMachineId(machine.getId()).orElse(null);
        UUID deviceId = device != null ? device.getId() : null;
        String imei = device != null ? device.getImei() : null;

        if (imei == null || imei.isBlank()) {
            throw new IllegalArgumentException("No device with IMEI bound to machine: " + machine.getId());
        }

        // Phase 2: at most one open command per machine. This is the fast
        // path with a clear error; the real guarantee is the partial unique
        // index uq_machine_commands_one_open, whose violation is mapped to
        // the same exception below.
        if (commandRepository.existsByMachineIdAndStatusIn(machine.getId(), OPEN_STATUSES)) {
            throw new CommandInProgressException(
                    "A command is already in progress for machine: " + machine.getId());
        }

        MachineCommand command = new MachineCommand();
        command.setOrganizationId(machine.getOrganizationId());
        command.setMachineId(machine.getId());
        command.setDeviceId(deviceId);
        command.setIssuedBy(issuedBy);
        command.setCommandType(commandType);
        command.setStatus(CommandStateMachine.CommandState.PENDING.name());
        command.setAttemptCount(0);
        command.setMaxAttempts(3);
        command.setSource(source);
        command.setScheduleId(scheduleId);

        try {
            // Flush inside the transaction so a unique-index violation from
            // two concurrent dispatches surfaces here — not at commit time,
            // where it could no longer be mapped to a clear error.
            command = commandRepository.saveAndFlush(command);
        } catch (DataIntegrityViolationException e) {
            // Only the one-open-command race is a user-facing 409. Any other
            // integrity violation (FK, not-null, ...) is a real server error
            // and must not be misreported as a busy machine.
            if (!isOneOpenCommandViolation(e)) {
                throw e;
            }
            throw new CommandInProgressException(
                    "A command is already in progress for machine: " + machine.getId(), e);
        }
        log.info("Created command id={} machineId={} type={} issuedBy={} source={} scheduleId={}",
                command.getId(), command.getMachineId(), command.getCommandType(), issuedBy, source, scheduleId);

        // Publish command to RabbitMQ for the device gateway to consume.
        // Per AGENTS.md rule 4: device communication is asynchronous via RabbitMQ.
        //
        // Defer publish until after the transaction commits to avoid a race condition:
        // if we publish inside the transaction, the gateway can process the command and
        // send back the SENT/ACK result before the command row is visible in the DB,
        // causing "Command not found" errors in CommandResultConsumer.
        final UUID commandId = command.getId();
        final UUID machineId = command.getMachineId();
        final String cmdType = command.getCommandType();
        final String imeiFinal = imei;
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                commandProducer.sendCommand(commandId, machineId, imeiFinal, cmdType);
            }
        });

        return command;
    }

    @Transactional(readOnly = true)
    public CommandResponse getCommand(UUID id) {
        MachineCommand command = commandRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Command not found: " + id));
        tenantGuard.validateTenantAccess(command.getOrganizationId());
        // SEC-02: validate customer assignment for the command's machine
        if (command.getMachineId() != null) {
            machineAccessPolicy.loadAndValidate(command.getMachineId());
        }
        return toResponse(command);
    }

    @Transactional(readOnly = true)
    public CommandStatusDto getCommandStatus(UUID id) {
        MachineCommand command = commandRepository.findById(id)
                .orElseThrow(() -> new IllegalArgumentException("Command not found: " + id));
        tenantGuard.validateTenantAccess(command.getOrganizationId());
        // SEC-02: validate customer assignment for the command's machine
        if (command.getMachineId() != null) {
            machineAccessPolicy.loadAndValidate(command.getMachineId());
        }
        return new CommandStatusDto(
                command.getId(),
                command.getStatus(),
                command.getAttemptCount(),
                command.getMaxAttempts(),
                command.getLastError(),
                command.getCompletedAt()
        );
    }

    @Transactional(readOnly = true)
    public Page<CommandResponse> listCommands(Pageable pageable) {
        UUID orgId = ownerContextService.getOrganizationId();
        return commandRepository.findByOrganizationId(orgId, pageable).map(this::toResponse);
    }

    @Transactional(readOnly = true)
    public Page<CommandResponse> listCommandsByMachine(UUID machineId, Pageable pageable) {
        // SEC-02: validate customer assignment before listing commands
        machineAccessPolicy.loadAndValidate(machineId);
        UUID orgId = ownerContextService.getOrganizationId();
        return commandRepository.findByOrganizationIdAndMachineId(orgId, machineId, pageable)
                .map(this::toResponse);
    }

    /**
     * True only when the violation is the Phase 2 one-open-command unique
     * index. Checks Hibernate's constraint name first, then the cause-chain
     * messages as a fallback (PostgreSQL includes the constraint name in the
     * error text). Any other constraint violation must surface as a server
     * error, not a "machine busy" refusal.
     */
    private static boolean isOneOpenCommandViolation(DataIntegrityViolationException e) {
        final String constraintName = "uq_machine_commands_one_open";
        for (Throwable t = e; t != null; t = t.getCause()) {
            if (t instanceof org.hibernate.exception.ConstraintViolationException cve
                    && constraintName.equalsIgnoreCase(cve.getConstraintName())) {
                return true;
            }
            if (t.getMessage() != null && t.getMessage().contains(constraintName)) {
                return true;
            }
        }
        return false;
    }

    // Command result handling (transitions, attempt recording, relay state)
    // lives in CommandResultProcessor — the single owner of the result path,
    // shared by the RabbitMQ consumer and the timeout scheduler under the
    // command row lock. ScheduleExecutionService drives its own reconciliation.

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

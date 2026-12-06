package com.yantrago.gateway.service;

import com.yantrago.gateway.queue.CommandResultProducer;
import com.yantrago.shared.queue.CommandResultMessage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.Locale;
import java.util.UUID;

/**
 * Command result service — processes ACK/reply from devices and publishes
 * CommandResultMessage to the backend via RabbitMQ.
 *
 * Implements the VehicleCommandService interface used by ConcoxV5ProtocolHandler.
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until ACK is received.
 * This service is where the ACK/FAILED transitions are published.
 *
 * Per AGENTS.md rule 6: all commands must be auditable.
 */
@Service
public class CommandResultService implements VehicleCommandService {

    private static final Logger log = LoggerFactory.getLogger(CommandResultService.class);

    private final CommandResultProducer commandResultProducer;
    private final PendingCommandRegistry pendingCommandRegistry;
    private final DeviceMappingCacheService deviceMappingCacheService;
    private final TelemetryForwardService telemetryForwardService;

    public CommandResultService(CommandResultProducer commandResultProducer,
                                  PendingCommandRegistry pendingCommandRegistry,
                                  DeviceMappingCacheService deviceMappingCacheService,
                                  TelemetryForwardService telemetryForwardService) {
        this.commandResultProducer = commandResultProducer;
        this.pendingCommandRegistry = pendingCommandRegistry;
        this.deviceMappingCacheService = deviceMappingCacheService;
        this.telemetryForwardService = telemetryForwardService;
    }

    @Override
    public void updateLockStateFromHeartbeat(String imei, boolean fuelCutOff) {
        log.debug("Lock state from heartbeat: imei={} fuelCutOff={}", imei, fuelCutOff);
        String deviceId = deviceMappingCacheService.getDeviceIdByImei(imei);
        if (deviceId == null) {
            return;
        }
        // The existing Concox parser supplies terminal-info bit 7.
        // Match dispatch polarity: RELAY,1# / fuel cut means machine OFF.
        // Report observed state via RabbitMQ; never synthesize a command ACK.
        telemetryForwardService.forwardFencingState(
                UUID.fromString(deviceId), imei, fuelCutOff ? "OFF" : "ON");
    }

    @Override
    public void processCommandReply(String imei, boolean success, String resultText, String fencingState) {
        log.info("Command reply: imei={} success={} resultText={} fencingState={}",
                imei, success, resultText, fencingState);

        if (success && fencingState == null) {
            fencingState = confirmedStateFromReply(resultText);
        }

        String status = success ? CommandResultMessage.STATUS_ACK : CommandResultMessage.STATUS_FAILED;
        String error = success ? null : "Device reported command failure: " + resultText;

        // Look up the pending commandId by IMEI
        UUID commandId = pendingCommandRegistry.remove(imei);
        if (commandId == null) {
            log.warn("No pending command for imei={} — reply ignored (success={} resultText={})",
                    imei, success, resultText);
            return;
        }

        // Publish the ACK/FAILED result to the backend via RabbitMQ
        publishResult(commandId, status, error, fencingState);
        log.info("Command reply processed: imei={} commandId={} status={} error={}", imei, commandId, status, error);

        // When the device acknowledges success, also publish DONE.
        // The device's reply IS the completion — there is no separate "done"
        // event from the device. Without DONE, the command stays in ACK
        // forever (the state machine requires ACK → DONE), and the mobile
        // timeout fires showing "Command failed."
        if (success) {
            publishResult(commandId, CommandResultMessage.STATUS_DONE, null, fencingState);
            log.info("Command completed: imei={} commandId={} status=DONE", imei, commandId);
        }
    }

    /**
     * Reads the relay state the device confirms in its BR05 command reply.
     *
     * Without this the command completes with no state, and the backend keeps
     * showing the old ON/OFF until the next heartbeat reports the relay bit.
     * Polarity matches CommandDispatchService: fuel cut means machine OFF.
     * A deferred cut ("GPS not fixed ... delay execution") has not switched
     * the relay, so it confirms nothing and the heartbeat stays authoritative.
     */
    private static String confirmedStateFromReply(String resultText) {
        if (resultText == null) {
            return null;
        }
        String text = resultText.toLowerCase(Locale.ROOT);
        if (text.contains("cut off the fuel supply: success")
                || (text.contains("already in the state") && text.contains("fuel supply cut off"))) {
            return "OFF";
        }
        if (text.contains("restore fuel supply: success")
                || text.contains("fuel supply to resume")
                || text.contains("fuel supply is on")) {
            return "ON";
        }
        return null;
    }

    /**
     * Publishes a command result for a specific command ID.
     * Called when the commandId is known (e.g. from a pending command map).
     */
    public void publishResult(UUID commandId, String status, String error) {
        publishResult(commandId, status, error, null);
    }

    private void publishResult(UUID commandId, String status, String error, String fencingState) {
        CommandResultMessage message = new CommandResultMessage(
                commandId, status, 1, error, Instant.now()
        );
        message.setFencingState(fencingState);
        commandResultProducer.publishCommandResult(message);
        log.info("Published command result: commandId={} status={}", commandId, status);
    }
}

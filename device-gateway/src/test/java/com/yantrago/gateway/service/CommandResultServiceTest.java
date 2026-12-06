package com.yantrago.gateway.service;

import com.yantrago.gateway.queue.CommandResultProducer;
import com.yantrago.shared.queue.CommandResultMessage;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

/**
 * Unit tests for CommandResultService.
 *
 * Per AGENTS.md rule 5: never assume a command succeeded until ACK is received.
 * Per AGENTS.md rule 6: all commands must be auditable.
 */
class CommandResultServiceTest {

    private CommandResultProducer commandResultProducer;
    private PendingCommandRegistry pendingCommandRegistry;
    private CommandResultService commandResultService;
    private DeviceMappingCacheService deviceMappingCacheService;
    private TelemetryForwardService telemetryForwardService;

    private final String imei = "123456789012345";
    private final UUID commandId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        commandResultProducer = mock(CommandResultProducer.class);
        pendingCommandRegistry = mock(PendingCommandRegistry.class);
        deviceMappingCacheService = mock(DeviceMappingCacheService.class);
        telemetryForwardService = mock(TelemetryForwardService.class);
        commandResultService = new CommandResultService(commandResultProducer, pendingCommandRegistry,
                deviceMappingCacheService, telemetryForwardService);
    }

    @Test
    void heartbeatReportsBothRelayStatesWithoutCompletingACommand() {
        UUID deviceId = UUID.randomUUID();
        when(deviceMappingCacheService.getDeviceIdByImei(imei)).thenReturn(deviceId.toString());

        commandResultService.updateLockStateFromHeartbeat(imei, true);
        commandResultService.updateLockStateFromHeartbeat(imei, false);

        // Fuel cut active (RELAY,1#) means the fence machine is OFF.
        var inOrder = inOrder(telemetryForwardService);
        inOrder.verify(telemetryForwardService).forwardFencingState(deviceId, imei, "OFF");
        inOrder.verify(telemetryForwardService).forwardFencingState(deviceId, imei, "ON");
        verifyNoInteractions(commandResultProducer, pendingCommandRegistry);
    }

    @Test
    void heartbeatWithoutDeviceMappingDoesNotPublishState() {
        commandResultService.updateLockStateFromHeartbeat(imei, false);
        verifyNoInteractions(telemetryForwardService, commandResultProducer, pendingCommandRegistry);
    }

    @Test
    @DisplayName("processCommandReply should publish ACK then DONE on success")
    void processCommandReply_shouldPublishAckThenDoneOnSuccess() {
        when(pendingCommandRegistry.remove(imei)).thenReturn(commandId);

        commandResultService.processCommandReply(imei, true, "OK", "ON");

        ArgumentCaptor<CommandResultMessage> captor = ArgumentCaptor.forClass(CommandResultMessage.class);
        verify(commandResultProducer, times(2)).publishCommandResult(captor.capture());

        List<CommandResultMessage> messages = captor.getAllValues();
        assertEquals(CommandResultMessage.STATUS_ACK, messages.get(0).getStatus());
        assertEquals(CommandResultMessage.STATUS_DONE, messages.get(1).getStatus());
        assertNull(messages.get(0).getError());
        assertNull(messages.get(1).getError());
        assertEquals("ON", messages.get(0).getFencingState());
        assertEquals("ON", messages.get(1).getFencingState());
    }

    private String publishedDoneState(String replyText) {
        reset(commandResultProducer);
        when(pendingCommandRegistry.remove(imei)).thenReturn(commandId);

        commandResultService.processCommandReply(imei, true, replyText, null);

        ArgumentCaptor<CommandResultMessage> captor = ArgumentCaptor.forClass(CommandResultMessage.class);
        verify(commandResultProducer, times(2)).publishCommandResult(captor.capture());
        CommandResultMessage done = captor.getAllValues().get(1);
        assertEquals(CommandResultMessage.STATUS_DONE, done.getStatus());
        return done.getFencingState();
    }

    @Test
    @DisplayName("Concox reply text confirms the relay state when the handler reports none")
    void processCommandReply_shouldDeriveStateFromConcoxReplyText() {
        // Reply texts as logged by production devices. Fuel cut = machine OFF.
        assertEquals("OFF", publishedDoneState("Cut off the fuel supply: Success! Speed:0 km/h."));
        assertEquals("ON", publishedDoneState("Restore fuel supply: Success!"));
        assertEquals("OFF", publishedDoneState(
                "Already in the state of of fuel supply cut off, the command is not running!"));
        assertEquals("ON", publishedDoneState(
                "Already in the state of fuel supply to resume, The command is not running!"));
        assertEquals("ON", publishedDoneState(
                "cancelled the command of cutting-off fuel supply; fuel supply is on"));
    }

    @Test
    @DisplayName("A deferred or unrecognised reply confirms no relay state")
    void processCommandReply_shouldNotGuessStateFromUnconfirmedReply() {
        // The device accepted the command but has not switched the relay yet.
        assertNull(publishedDoneState("GPS not fixed, Cut off the fuel supply operation delay execution!"));
        assertNull(publishedDoneState("OK"));
        assertNull(publishedDoneState(null));
    }

    @Test
    @DisplayName("A handler-reported state wins over the reply text")
    void processCommandReply_shouldKeepHandlerReportedState() {
        when(pendingCommandRegistry.remove(imei)).thenReturn(commandId);

        commandResultService.processCommandReply(imei, true, "Restore fuel supply: Success!", "OFF");

        ArgumentCaptor<CommandResultMessage> captor = ArgumentCaptor.forClass(CommandResultMessage.class);
        verify(commandResultProducer, times(2)).publishCommandResult(captor.capture());
        assertEquals("OFF", captor.getAllValues().get(1).getFencingState());
    }

    @Test
    @DisplayName("processCommandReply should publish only FAILED on failure")
    void processCommandReply_shouldPublishFailedOnFailure() {
        when(pendingCommandRegistry.remove(imei)).thenReturn(commandId);

        commandResultService.processCommandReply(imei, false, "Device error", "OFF");

        ArgumentCaptor<CommandResultMessage> captor = ArgumentCaptor.forClass(CommandResultMessage.class);
        verify(commandResultProducer, times(1)).publishCommandResult(captor.capture());
        assertEquals(CommandResultMessage.STATUS_FAILED, captor.getValue().getStatus());
        assertTrue(captor.getValue().getError().contains("Device reported command failure"));
    }

    @Test
    @DisplayName("processCommandReply should ignore reply when no pending command")
    void processCommandReply_shouldIgnoreWhenNoPendingCommand() {
        when(pendingCommandRegistry.remove(imei)).thenReturn(null);

        commandResultService.processCommandReply(imei, true, "OK", "ON");

        verify(commandResultProducer, never()).publishCommandResult(any());
    }
}

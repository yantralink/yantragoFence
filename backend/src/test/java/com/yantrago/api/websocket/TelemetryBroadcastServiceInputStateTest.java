package com.yantrago.api.websocket;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.messaging.simp.SimpMessagingTemplate;

import java.time.LocalDateTime;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * Tests the input-state exposure in WebSocket payloads
 * (docs/FENCE_FAULT_AC_INPUT_DESIGN.md Phase 2).
 */
class TelemetryBroadcastServiceInputStateTest {

    private SimpMessagingTemplate messagingTemplate;
    private TelemetryBroadcastService service;

    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        messagingTemplate = mock(SimpMessagingTemplate.class);
        service = new TelemetryBroadcastService(messagingTemplate);
    }

    @SuppressWarnings("unchecked")
    private Map<String, Object> capturePayload() {
        ArgumentCaptor<Map<String, Object>> captor = ArgumentCaptor.forClass(Map.class);
        verify(messagingTemplate).convertAndSend(eq("/topic/telemetry/" + machineId), captor.capture());
        return captor.getValue();
    }

    @Test
    @DisplayName("regular telemetry frame carries the sticky input states")
    void regularFrame_carriesInputStates() {
        service.broadcastTelemetry(machineId, deviceId, 12.4, 80.0, 3,
                true, null, LocalDateTime.now(), "OFF", "ON", false);

        Map<String, Object> payload = capturePayload();
        assertEquals("ON", payload.get("inputChargingState"));
        assertEquals(false, payload.get("fenceFaultActive"));
    }

    @Test
    @DisplayName("input-state transition broadcast is partial — only the changed field non-null")
    void transitionBroadcast_partialPayload() {
        service.broadcastInputState(machineId, deviceId, "OFF", null);

        Map<String, Object> payload = capturePayload();
        assertEquals("OFF", payload.get("inputChargingState"));
        assertNull(payload.get("fenceFaultActive"));
        // voltage etc. are absent entirely — clients merge, never overwrite
        assertFalse(payload.containsKey("voltage"));
        assertNotNull(payload.get("timestamp"));
    }

    @Test
    @DisplayName("fault-clear transition broadcast carries fenceFaultActive=false")
    void faultClear_broadcastsFalse() {
        service.broadcastInputState(machineId, deviceId, null, false);

        Map<String, Object> payload = capturePayload();
        assertEquals(false, payload.get("fenceFaultActive"));
        assertNull(payload.get("inputChargingState"));
    }

    @Test
    @DisplayName("null machineId skips the send entirely")
    void nullMachine_skipped() {
        service.broadcastInputState(null, deviceId, "ON", null);

        verifyNoInteractions(messagingTemplate);
    }
}

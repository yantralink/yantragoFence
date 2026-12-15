package com.yantrago.gateway.tcp.concox;

import com.yantrago.gateway.queue.DeviceEventProducer;
import com.yantrago.gateway.service.DeviceAuthService;
import com.yantrago.gateway.service.DeviceHeartbeatService;
import com.yantrago.gateway.service.DeviceMappingCacheService;
import com.yantrago.gateway.service.GpsIngestService;
import com.yantrago.gateway.service.VehicleCommandService;
import com.yantrago.gateway.tcp.DeviceConnectionRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.nio.charset.StandardCharsets;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class ConcoxV5ProtocolHandlerCommandReplyTest {

    private static final String TEST_IMEI = "123456789012345";
    private static final String CLIENT_ID = "client-command-reply";

    private VehicleCommandService vehicleCommandService;
    private ConcoxV5ProtocolHandler handler;

    @BeforeEach
    void setUp() {
        DeviceConnectionRegistry connectionRegistry = mock(DeviceConnectionRegistry.class);
        vehicleCommandService = mock(VehicleCommandService.class);
        GpsIngestService gpsIngestService = mock(GpsIngestService.class);
        DeviceMappingCacheService deviceMappingCacheService = mock(DeviceMappingCacheService.class);
        DeviceEventProducer deviceEventProducer = mock(DeviceEventProducer.class);
        DeviceHeartbeatService deviceHeartbeatService = mock(DeviceHeartbeatService.class);
        DeviceAuthService deviceAuthService = mock(DeviceAuthService.class);
        when(deviceAuthService.authenticateByImei(anyString())).thenReturn(UUID.randomUUID());

        handler = new ConcoxV5ProtocolHandler(
                connectionRegistry, vehicleCommandService, gpsIngestService,
                deviceMappingCacheService, deviceEventProducer, deviceHeartbeatService,
                deviceAuthService
        );
    }

    @Test
    @DisplayName("0x15 OFF reply from production is parsed and forwarded")
    void handlePacket_shouldProcessDifferentiatedOffReply() {
        login();

        byte[] packet = hex("78781D15150000000052454C41592C31233D53756363657373210001001308010D0A");
        byte[] response = handler.handlePacket(packet, CLIENT_ID);

        assertNull(response);
        verify(vehicleCommandService).processCommandReply(
                eq(TEST_IMEI), eq(true), eq("RELAY,1#=Success!"), isNull());
    }

    @Test
    @DisplayName("0x15 ON reply from production is parsed and forwarded")
    void handlePacket_shouldProcessDifferentiatedOnReply() {
        login();

        byte[] packet = hex("78781D15150000000052454C41592C30233D53756363657373210001001DA9550D0A");
        byte[] response = handler.handlePacket(packet, CLIENT_ID);

        assertNull(response);
        verify(vehicleCommandService).processCommandReply(
                eq(TEST_IMEI), eq(true), eq("RELAY,0#=Success!"), isNull());
    }

    @Test
    @DisplayName("0x15 reply without success text is forwarded as failed")
    void handlePacket_shouldMarkNonSuccessDifferentiatedReplyFailed() {
        login();
        byte[] packet = hex("78781D15150000000052454C41592C31233D53756363657373210001001308010D0A");
        packet[18] = 'X';

        handler.handlePacket(packet, CLIENT_ID);

        verify(vehicleCommandService).processCommandReply(
                eq(TEST_IMEI), eq(false), eq("RELAY,1#=Xuccess!"), isNull());
    }

    @Test
    @DisplayName("0x15 unsuccessful reply is not confused with success")
    void handlePacket_shouldNotTreatUnsuccessfulAsSuccess() {
        login();
        byte[] packet = replyPacket("RELAY,1#=Unsuccessful!");

        handler.handlePacket(packet, CLIENT_ID);

        verify(vehicleCommandService).processCommandReply(
                eq(TEST_IMEI), eq(false), eq("RELAY,1#=Unsuccessful!"), isNull());
    }

    @Test
    @DisplayName("Truncated 0x15 reply is ignored safely")
    void handlePacket_shouldIgnoreTruncatedDifferentiatedReply() {
        login();
        byte[] packet = hex("78781D15150000000052454C41592C31233D537563");

        assertDoesNotThrow(() -> handler.handlePacket(packet, CLIENT_ID));
        verify(vehicleCommandService, never()).processCommandReply(anyString(), anyBoolean(), anyString(), isNull());
    }

    @Test
    @DisplayName("0x15 reply without a logged-in IMEI is ignored")
    void handlePacket_shouldIgnoreDifferentiatedReplyForUnknownClient() {
        byte[] packet = hex("78781D15150000000052454C41592C31233D53756363657373210001001308010D0A");

        handler.handlePacket(packet, "unknown-client");

        verify(vehicleCommandService, never()).processCommandReply(anyString(), anyBoolean(), anyString(), isNull());
    }

    private void login() {
        byte[] loginPacket = new byte[]{
                0x78, 0x78,
                0x0D,
                0x01,
                0x01, 0x23, 0x45, 0x67, (byte) 0x89, 0x01, 0x23, 0x45,
                0x00, 0x01,
                0x00, 0x00,
                0x0D, 0x0A
        };
        handler.handlePacket(loginPacket, CLIENT_ID);
    }

    private static byte[] replyPacket(String text) {
        byte[] content = text.getBytes(StandardCharsets.US_ASCII);
        int commandLength = 4 + content.length;
        int length = 1 + 1 + commandLength + 2 + 2 + 2;
        byte[] packet = new byte[2 + 1 + length + 2];
        packet[0] = 0x78;
        packet[1] = 0x78;
        packet[2] = (byte) length;
        packet[3] = 0x15;
        packet[4] = (byte) commandLength;
        System.arraycopy(content, 0, packet, 9, content.length);
        int pos = 9 + content.length;
        packet[pos++] = 0x00;
        packet[pos++] = 0x01;
        packet[pos++] = 0x00;
        packet[pos++] = 0x01;
        packet[pos++] = 0x00;
        packet[pos++] = 0x00;
        packet[pos++] = 0x0D;
        packet[pos] = 0x0A;
        return packet;
    }

    private static byte[] hex(String hex) {
        byte[] bytes = new byte[hex.length() / 2];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) Integer.parseInt(hex.substring(i * 2, i * 2 + 2), 16);
        }
        return bytes;
    }
}

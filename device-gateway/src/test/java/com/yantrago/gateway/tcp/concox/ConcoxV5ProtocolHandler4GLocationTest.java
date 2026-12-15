package com.yantrago.gateway.tcp.concox;

import com.yantrago.gateway.model.GpsIngestRequest;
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
import org.mockito.ArgumentCaptor;

import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.*;

class ConcoxV5ProtocolHandler4GLocationTest {

    private static final String TEST_IMEI = "865226083572367";

    private static final String REAL_ACC_ON_PACKET =
            "78 78 2E A0 1A 0C 0F 0D 10 17 CF 02 43 B8 0E 08 7D 3E 6F 00 14 F8 " +
            "81 94 00 5A 00 00 13 72 00 00 00 00 0D 9C 23 01 01 00 00 00 00 00 00 00 0D 1A D5 0D 0A";

    private static final String REAL_ACC_OFF_PACKET =
            "78 78 2E A0 1A 0C 0F 0D 0D 17 CF 02 43 B7 50 08 7D 35 96 00 14 00 " +
            "81 94 00 5A 00 00 13 72 00 00 00 00 0E 5E D1 07 00 00 00 00 00 00 00 00 04 59 EE 0D 0A";

    private GpsIngestService gpsIngestService;
    private DeviceMappingCacheService deviceMappingCacheService;
    private ConcoxV5ProtocolHandler handler;

    @BeforeEach
    void setUp() {
        DeviceConnectionRegistry connectionRegistry = mock(DeviceConnectionRegistry.class);
        VehicleCommandService vehicleCommandService = mock(VehicleCommandService.class);
        gpsIngestService = mock(GpsIngestService.class);
        deviceMappingCacheService = mock(DeviceMappingCacheService.class);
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
    @DisplayName("0xA0 should parse real captured packet with two-byte MNC and forward location")
    void handlePacket_shouldParseReal4GLocationPacketWithTwoByteMnc() {
        String clientId = "client-4g-real-acc-on";
        String deviceId = registerClient(clientId);

        byte[] response = handler.handlePacket(hex(REAL_ACC_ON_PACKET), clientId);

        assertNull(response, "0xA0 positioning packets do not require a server reply");
        GpsIngestRequest request = captureSingleIngestRequest();
        assertEquals(deviceId, request.getDeviceId());
        assertEquals(21.106923333, request.getLat(), 0.000001);
        assertEquals(79.125395, request.getLng(), 0.000001);
        assertEquals(0.0, request.getSpeedKph(), 0.0001);
        assertEquals(248.0, request.getHeading(), 0.0001);
        assertTrue(request.getIgnitionOn());
        assertEquals(15, request.getGpsSatelliteCount());
        assertNull(request.getExternalPowerConnected());
        assertNull(request.getGsmSignalStrength());
        long expectedSentAt = LocalDateTime.of(2026, 12, 15, 13, 16, 23)
                .toEpochSecond(ZoneOffset.UTC) * 1000;
        assertEquals(expectedSentAt, request.getSentAt());
    }

    @Test
    @DisplayName("0xA0 should decode ACC off from real captured packet")
    void handlePacket_shouldDecodeAccOffFromReal4GLocationPacket() {
        String clientId = "client-4g-real-acc-off";
        registerClient(clientId);

        handler.handlePacket(hex(REAL_ACC_OFF_PACKET), clientId);

        GpsIngestRequest request = captureSingleIngestRequest();
        assertFalse(request.getIgnitionOn());
        assertEquals(21.106818333, request.getLat(), 0.000001);
        assertEquals(79.124136667, request.getLng(), 0.000001);
        assertEquals(0.0, request.getHeading(), 0.0001);
    }

    @Test
    @DisplayName("0xA0 should align LAC Cell ID and ACC correctly when MNC is one byte")
    void handlePacket_shouldParse4GLocationPacketWithOneByteMnc() {
        String clientId = "client-4g-one-byte-mnc";
        registerClient(clientId);
        byte[] packet = build4GLocationPacket(false, true, 0x1400, 1);

        handler.handlePacket(packet, clientId);

        GpsIngestRequest request = captureSingleIngestRequest();
        assertTrue(request.getIgnitionOn());
        assertEquals(21.106923333, request.getLat(), 0.000001);
        assertEquals(79.125395, request.getLng(), 0.000001);
    }

    @Test
    @DisplayName("0xA0 should parse packet when optional mileage field is absent")
    void handlePacket_shouldParse4GLocationPacketWithoutMileage() {
        String clientId = "client-4g-no-mileage";
        registerClient(clientId);
        byte[] packet = build4GLocationPacket(true, false, 0x1400, 0);

        handler.handlePacket(packet, clientId);

        GpsIngestRequest request = captureSingleIngestRequest();
        assertFalse(request.getIgnitionOn());
        assertEquals(21.106923333, request.getLat(), 0.000001);
        assertEquals(79.125395, request.getLng(), 0.000001);
    }

    @Test
    @DisplayName("0xA0 should not forward location when GPS positioned bit is clear")
    void handlePacket_shouldNotForward4GLocationWhenGpsNotPositioned() {
        String clientId = "client-4g-not-positioned";
        registerClient(clientId);
        byte[] packet = build4GLocationPacket(true, true, 0x0400, 1);

        handler.handlePacket(packet, clientId);

        verify(gpsIngestService, never()).ingest(any());
    }

    @Test
    @DisplayName("0xA0 should ignore malformed short packet without throwing")
    void handlePacket_shouldIgnoreMalformedShort4GLocationPacket() {
        byte[] packet = new byte[]{
                0x78, 0x78, 0x05, (byte) 0xA0,
                0x00, 0x01, 0x00, 0x00,
                0x0D, 0x0A
        };

        assertDoesNotThrow(() -> handler.handlePacket(packet, "client-4g-short"));
        verify(gpsIngestService, never()).ingest(any());
    }

    @Test
    @DisplayName("0x22 legacy GPS packet should continue forwarding after adding 0xA0 support")
    void handlePacket_shouldContinueForwardingLegacy2GLocationPacket() {
        String clientId = "client-2g-regression";
        registerClient(clientId);

        handler.handlePacket(buildLegacy2GLocationPacket(), clientId);

        GpsIngestRequest request = captureSingleIngestRequest();
        assertEquals(18.0, request.getLat(), 0.000001);
        assertEquals(73.0, request.getLng(), 0.000001);
        assertTrue(request.getIgnitionOn());
    }

    private String registerClient(String clientId) {
        byte[] loginPacket = hex(
                "78 78 0D 01 08 65 22 60 83 57 23 67 00 01 D2 CF 0D 0A"
        );
        handler.handlePacket(loginPacket, clientId);
        String deviceId = UUID.randomUUID().toString();
        when(deviceMappingCacheService.getDeviceIdByImei(TEST_IMEI)).thenReturn(deviceId);
        return deviceId;
    }

    private GpsIngestRequest captureSingleIngestRequest() {
        ArgumentCaptor<GpsIngestRequest> captor = ArgumentCaptor.forClass(GpsIngestRequest.class);
        verify(gpsIngestService).ingest(captor.capture());
        return captor.getValue();
    }

    private byte[] build4GLocationPacket(boolean twoByteMnc, boolean includeMileage,
                                         int courseStatus, int acc) {
        int mncLength = twoByteMnc ? 2 : 1;
        int contentLength = 35 + mncLength + (includeMileage ? 4 : 0);
        int declaredLength = 1 + contentLength + 2 + 2;
        byte[] packet = new byte[3 + declaredLength + 2];
        packet[0] = 0x78;
        packet[1] = 0x78;
        packet[2] = (byte) declaredLength;
        packet[3] = (byte) 0xA0;
        packet[4] = 0x1A;
        packet[5] = 0x0C;
        packet[6] = 0x0F;
        packet[7] = 0x0D;
        packet[8] = 0x10;
        packet[9] = 0x17;
        packet[10] = (byte) 0xCF;
        writeInt32(packet, 11, 37992462);
        writeInt32(packet, 15, 142425711);
        packet[19] = 0;
        packet[20] = (byte) (courseStatus >> 8);
        packet[21] = (byte) courseStatus;

        int mcc = 404 | (twoByteMnc ? 0x8000 : 0);
        packet[22] = (byte) (mcc >> 8);
        packet[23] = (byte) mcc;

        int cursor = 24;
        if (twoByteMnc) {
            packet[cursor++] = 0;
            packet[cursor++] = 0x5A;
        } else {
            packet[cursor++] = 0x5A;
        }
        writeInt32(packet, cursor, 4978);
        cursor += 4;
        writeInt64(packet, cursor, 228336385L);
        cursor += 8;
        packet[cursor++] = (byte) acc;
        packet[cursor++] = 0;
        packet[cursor++] = 0;
        if (includeMileage) {
            writeInt32(packet, cursor, 0);
            cursor += 4;
        }
        packet[cursor++] = 0;
        packet[cursor++] = 1;
        packet[cursor++] = 0;
        packet[cursor++] = 0;
        packet[cursor++] = 0x0D;
        packet[cursor] = 0x0A;
        return packet;
    }

    private byte[] buildLegacy2GLocationPacket() {
        byte[] packet = new byte[38];
        packet[0] = 0x78;
        packet[1] = 0x78;
        packet[2] = 0x22;
        packet[3] = 0x22;
        packet[4] = 0x1A;
        packet[5] = 0x0C;
        packet[6] = 0x0F;
        packet[7] = 0x0D;
        packet[8] = 0x10;
        packet[9] = 0x17;
        packet[10] = 0x03;
        writeInt32(packet, 11, 32400000);
        writeInt32(packet, 15, 131400000);
        packet[19] = 0;
        packet[20] = 0x14;
        packet[21] = 0;
        packet[22] = 0x01;
        packet[23] = (byte) 0x94;
        packet[24] = 0x5A;
        packet[25] = 0;
        packet[26] = 0x10;
        packet[27] = 0;
        packet[28] = 0;
        packet[29] = 1;
        packet[30] = 1;
        packet[31] = 0;
        packet[32] = 0;
        packet[33] = 1;
        packet[34] = 0;
        packet[35] = 0;
        packet[36] = 0x0D;
        packet[37] = 0x0A;
        return packet;
    }

    private void writeInt32(byte[] packet, int offset, int value) {
        for (int i = 0; i < 4; i++) {
            packet[offset + i] = (byte) (value >>> ((3 - i) * 8));
        }
    }

    private void writeInt64(byte[] packet, int offset, long value) {
        for (int i = 0; i < 8; i++) {
            packet[offset + i] = (byte) (value >>> ((7 - i) * 8));
        }
    }

    private byte[] hex(String hex) {
        String[] parts = hex.trim().split("\\s+");
        byte[] bytes = new byte[parts.length];
        for (int i = 0; i < parts.length; i++) {
            bytes[i] = (byte) Integer.parseInt(parts[i], 16);
        }
        return bytes;
    }
}

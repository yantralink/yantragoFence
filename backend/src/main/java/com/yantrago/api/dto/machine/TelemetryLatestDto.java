package com.yantrago.api.dto.machine;

import java.time.Instant;
import java.time.LocalDateTime;
import java.util.UUID;

/**
 * Latest telemetry snapshot for a machine's bound device.
 *
 * Returned by GET /api/v1/machines/{id}/telemetry/latest.
 * Fields are null when no heartbeat/alarm packet has been received yet.
 *
 * Per BR05 protocol:
 * - batteryPct: approximate 0–100 from the 7-level voltage enum (heartbeat/alarm only)
 * - charging: Terminal Info Bit2 (true = external power connected)
 * - gsmSignal: 0–4 from the GSM signal level byte (heartbeat/alarm only)
 * - voltage: external power voltage in volts from 0x94 info packet (type 0x00)
 */
public class TelemetryLatestDto {

    private UUID deviceId;
    private MachineStatusSnapshot machineStatus;
    private Double batteryPct;
    private Boolean charging;
    private Integer gsmSignal;
    private Double voltage;
    private Boolean ignitionOn;   // true = ACC high (engine on), null = unknown
    private LocalDateTime ignitionUpdatedAt; // when the device last reported ACC (V61), null = never
    private Instant batteryObservedAt;
    private Instant voltageObservedAt;
    private Instant chargingObservedAt;
    private Instant gsmObservedAt;
    private LocalDateTime lastTelemetryAt;

    public TelemetryLatestDto() {}

    public UUID getDeviceId() { return deviceId; }
    public void setDeviceId(UUID deviceId) { this.deviceId = deviceId; }
    public MachineStatusSnapshot getMachineStatus() { return machineStatus; }
    public void setMachineStatus(MachineStatusSnapshot machineStatus) { this.machineStatus = machineStatus; }

    public TelemetryLatestDto(Double batteryPct, Boolean charging, Integer gsmSignal,
                              Double voltage, LocalDateTime lastTelemetryAt) {
        this(batteryPct, charging, gsmSignal, voltage, null, lastTelemetryAt);
    }

    public TelemetryLatestDto(Double batteryPct, Boolean charging, Integer gsmSignal,
                              Double voltage, Boolean ignitionOn, LocalDateTime lastTelemetryAt) {
        this(batteryPct, charging, gsmSignal, voltage, ignitionOn, null, lastTelemetryAt);
    }

    public TelemetryLatestDto(Double batteryPct, Boolean charging, Integer gsmSignal,
                              Double voltage, Boolean ignitionOn, LocalDateTime ignitionUpdatedAt,
                              LocalDateTime lastTelemetryAt) {
        this.batteryPct = batteryPct;
        this.charging = charging;
        this.gsmSignal = gsmSignal;
        this.voltage = voltage;
        this.ignitionOn = ignitionOn;
        this.ignitionUpdatedAt = ignitionUpdatedAt;
        this.lastTelemetryAt = lastTelemetryAt;
    }

    public Double getBatteryPct() { return batteryPct; }
    public void setBatteryPct(Double batteryPct) { this.batteryPct = batteryPct; }
    public Boolean getCharging() { return charging; }
    public void setCharging(Boolean charging) { this.charging = charging; }
    public Integer getGsmSignal() { return gsmSignal; }
    public void setGsmSignal(Integer gsmSignal) { this.gsmSignal = gsmSignal; }
    public Double getVoltage() { return voltage; }
    public void setVoltage(Double voltage) { this.voltage = voltage; }
    public Boolean getIgnitionOn() { return ignitionOn; }
    public void setIgnitionOn(Boolean ignitionOn) { this.ignitionOn = ignitionOn; }
    public LocalDateTime getIgnitionUpdatedAt() { return ignitionUpdatedAt; }
    public void setIgnitionUpdatedAt(LocalDateTime ignitionUpdatedAt) { this.ignitionUpdatedAt = ignitionUpdatedAt; }
    public Instant getBatteryObservedAt() { return batteryObservedAt; }
    public void setBatteryObservedAt(Instant batteryObservedAt) { this.batteryObservedAt = batteryObservedAt; }
    public Instant getVoltageObservedAt() { return voltageObservedAt; }
    public void setVoltageObservedAt(Instant voltageObservedAt) { this.voltageObservedAt = voltageObservedAt; }
    public Instant getChargingObservedAt() { return chargingObservedAt; }
    public void setChargingObservedAt(Instant chargingObservedAt) { this.chargingObservedAt = chargingObservedAt; }
    public Instant getGsmObservedAt() { return gsmObservedAt; }
    public void setGsmObservedAt(Instant gsmObservedAt) { this.gsmObservedAt = gsmObservedAt; }
    public LocalDateTime getLastTelemetryAt() { return lastTelemetryAt; }
    public void setLastTelemetryAt(LocalDateTime lastTelemetryAt) { this.lastTelemetryAt = lastTelemetryAt; }
}

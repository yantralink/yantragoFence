package com.yantrago.api.dto.machine;

import java.time.LocalDateTime;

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

    private Double batteryPct;
    private Boolean charging;
    private Integer gsmSignal;
    private Double voltage;
    private Boolean ignitionOn;   // true = ACC high (engine on), null = unknown
    private LocalDateTime ignitionUpdatedAt; // when the device last reported ACC (V61), null = never
    private LocalDateTime lastTelemetryAt;
    // Input-driven states from device_states (docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
    // Null when the device has no device_states row yet (rows are created lazily).
    private String inputChargingState;   // ON / OFF / UNKNOWN — AC input wire state
    private Boolean fenceFaultActive;    // true while a fence-fault episode is open

    public TelemetryLatestDto() {}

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
        this(batteryPct, charging, gsmSignal, voltage, ignitionOn, ignitionUpdatedAt,
                lastTelemetryAt, null, null);
    }

    public TelemetryLatestDto(Double batteryPct, Boolean charging, Integer gsmSignal,
                              Double voltage, Boolean ignitionOn, LocalDateTime ignitionUpdatedAt,
                              LocalDateTime lastTelemetryAt,
                              String inputChargingState, Boolean fenceFaultActive) {
        this.batteryPct = batteryPct;
        this.charging = charging;
        this.gsmSignal = gsmSignal;
        this.voltage = voltage;
        this.ignitionOn = ignitionOn;
        this.ignitionUpdatedAt = ignitionUpdatedAt;
        this.lastTelemetryAt = lastTelemetryAt;
        this.inputChargingState = inputChargingState;
        this.fenceFaultActive = fenceFaultActive;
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
    public LocalDateTime getLastTelemetryAt() { return lastTelemetryAt; }
    public void setLastTelemetryAt(LocalDateTime lastTelemetryAt) { this.lastTelemetryAt = lastTelemetryAt; }
    public String getInputChargingState() { return inputChargingState; }
    public void setInputChargingState(String inputChargingState) { this.inputChargingState = inputChargingState; }
    public Boolean getFenceFaultActive() { return fenceFaultActive; }
    public void setFenceFaultActive(Boolean fenceFaultActive) { this.fenceFaultActive = fenceFaultActive; }
}

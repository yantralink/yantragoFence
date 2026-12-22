package com.yantrago.api.service.machinestatus;

import com.yantrago.api.service.machinestatus.MachineStatusRules.Decision;
import com.yantrago.api.service.machinestatus.MachineStatusRules.State;
import com.yantrago.shared.queue.TelemetryMessage;

import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.UUID;

record StatusDevice(UUID id, UUID org, UUID machine, String imei, Instant boundAt,
                    Inputs inputs, Decision previous, Boolean lastFault, boolean serverOwned,
                    long revision, Instant evaluatedAt, boolean pending, Instant nextExpiry,
                    Instant chargingAt, Instant gsmAt, Instant relayAt) {

    record Windows(Duration battery, Duration voltage, Duration acc) {
        Windows {
            for (Duration window : new Duration[]{battery, voltage, acc}) {
                if (window.isNegative() || window.isZero() || window.compareTo(Duration.ofDays(1)) > 0) {
                    throw new IllegalArgumentException("Status freshness must be positive and at most one day");
                }
            }
        }
    }

    record Reading<T>(T value, Instant at) {
        Reading<T> merge(T next, Instant observed) {
            // First observation wins ties, including redelivery at PostgreSQL microsecond precision.
            if (next == null || observed == null || (at != null && !observed.isAfter(at))) return this;
            return new Reading<>(next, observed);
        }

        Instant expiry(Instant now, Duration window) {
            if (at == null || at.isAfter(now.plusSeconds(30))) return null;
            Instant deadline = at.plus(window);
            return deadline.isAfter(now) ? deadline : null;
        }

        T fresh(Instant now, Duration window) {
            return expiry(now, window) == null ? null : value;
        }
    }

    record Inputs(Reading<Double> battery, Reading<Double> voltage, Reading<Boolean> acc) {
        Decision evaluate(MachineStatusRules rules, Instant now, Windows windows) {
            if (rules == null) return new Decision(0, State.UNKNOWN, State.UNKNOWN);
            return rules.evaluate(battery.fresh(now, windows.battery), voltage.fresh(now, windows.voltage),
                    acc.fresh(now, windows.acc));
        }

        Instant nextExpiry(Instant now, Windows windows) {
            Instant next = battery.expiry(now, windows.battery);
            Instant volts = voltage.expiry(now, windows.voltage);
            Instant ignition = acc.expiry(now, windows.acc);
            if (volts != null && (next == null || volts.isBefore(next))) next = volts;
            return ignition != null && (next == null || ignition.isBefore(next)) ? ignition : next;
        }
    }

    // Keep the original packet for history. Only accepted fields may update latest state or reach live clients.
    TelemetryMessage accepted(TelemetryMessage packet, Instant now) {
        if (packet.getTimestamp() == null) return null;
        Instant at = packet.getTimestamp().truncatedTo(ChronoUnit.MICROS);
        if (at.isAfter(now.plusSeconds(30)) || (boundAt != null && at.isBefore(boundAt))) return null;
        var accepted = new TelemetryMessage(id, imei,
                newer(at, inputs.voltage.at) ? packet.getVoltage() : null,
                newer(at, inputs.battery.at) ? packet.getBattery() : null,
                newer(at, gsmAt) ? packet.getGsmSignal() : null,
                newer(at, chargingAt) ? packet.getCharging() : null,
                newer(at, inputs.acc.at) ? packet.getIgnitionOn() : null, at);
        if (newer(at, relayAt)) accepted.setFencingState(packet.getFencingState());
        return accepted;
    }

    private boolean newer(Instant at, Instant previous) {
        return previous == null || at.isAfter(previous);
    }

    Inputs merge(TelemetryMessage accepted) {
        Instant at = accepted.getTimestamp();
        return new Inputs(inputs.battery.merge(accepted.getBattery(), at),
                inputs.voltage.merge(accepted.getVoltage(), at),
                inputs.acc.merge(accepted.getIgnitionOn(), at));
    }
}

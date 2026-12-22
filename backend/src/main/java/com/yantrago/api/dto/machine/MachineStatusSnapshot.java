package com.yantrago.api.dto.machine;

import com.yantrago.api.model.Device;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.machinestatus.MachineStatusRules.State;

import java.time.Duration;
import java.time.Instant;

/** UTC strings keep the HTTP and STOMP contracts identical across Jackson configurations. */
public record MachineStatusSnapshot(State fenceFault, State charging, long rulesVersion,
                                    long revision, String evaluatedAt, String validUntil, String boundAt, Long validForMs) {
    private static final Duration LEGACY_VALIDITY = Duration.ofMinutes(15);

    public static MachineStatusSnapshot fromDevice(Device device) {
        if (!device.isStatusServerOwned()) {
            return legacy(device.getBatteryPct(), device.getStatusRevision(),
                    device.getBatteryObservedAt(), device.getStatusBoundAt());
        }
        return calculated(State.valueOf(device.getStatusFault()), State.valueOf(device.getStatusCharging()),
                device.getStatusRulesVersion(), device.getStatusRevision(), device.getStatusEvaluatedAt(),
                device.getStatusNextExpiry(), device.getStatusBoundAt());
    }

    public static MachineStatusSnapshot legacy(Double level, long revision, Instant observed, Instant bound) {
        boolean known = level != null && observed != null && Double.isFinite(level);
        State fault = known ? state(BatteryStateAlertService.isFault(level)) : State.UNKNOWN;
        State charging = known ? state(level == 0 || level == 60) : State.UNKNOWN;
        return calculated(fault, charging, 0, revision, observed,
                known ? observed.plus(LEGACY_VALIDITY) : null, bound);
    }

    public static MachineStatusSnapshot calculated(State fault, State charging, long version,
            long revision, Instant evaluated, Instant deadline, Instant bound) {
        // A delayed sweep must not expose an expired positive reading to REST clients.
        if (deadline != null && !deadline.isAfter(Instant.now())) {
            fault = State.UNKNOWN;
            charging = State.UNKNOWN;
        }
        Instant generated = Instant.now();
        Long remaining = deadline == null ? null : Math.max(0, Duration.between(generated, deadline).toMillis());
        return new MachineStatusSnapshot(fault, charging, version, revision,
                utc(evaluated), utc(deadline), utc(bound), remaining);
    }

    private static State state(boolean value) {
        return value ? State.ON : State.OFF;
    }

    private static String utc(Instant value) {
        return value == null ? null : value.toString();
    }
}

package com.yantrago.api.service.machinestatus;

import java.util.List;
import java.util.Set;

import static com.yantrago.api.service.machinestatus.MachineStatusRules.State.*;

/** A single immutable version evaluates both bulbs. Null inputs mean unavailable. */
public record MachineStatusRules(long version, Rule fenceFault, Rule charging) {
    static final Set<Integer> LEVELS = Set.of(0, 10, 20, 40, 60, 80, 100);
    // BR05 0x94 transmits unsigned 16-bit centivolts.
    static final double MAX_VOLTAGE = 65535 / 100.0;

    public enum State { ON, OFF, UNKNOWN }
    public record Decision(long rulesVersion, State fenceFault, State charging) {}

    public Decision evaluate(Double batteryPct, Double voltage, Boolean accOn) {
        Integer level = batteryPct != null && batteryPct == batteryPct.intValue()
                && LEVELS.contains(batteryPct.intValue()) ? batteryPct.intValue() : null;
        Double volts = voltage != null && voltage >= 0 && voltage <= MAX_VOLTAGE ? voltage : null;
        return new Decision(version, fenceFault.evaluate(level, volts, accOn),
                charging.evaluate(level, volts, accOn));
    }

    public record Rule(boolean enabled, boolean requireAccOn, List<Condition> conditions) {
        public Rule {
            conditions = List.copyOf(conditions);
        }

        private State evaluate(Integer level, Double voltage, Boolean accOn) {
            if (!enabled || (requireAccOn && Boolean.FALSE.equals(accOn))) return OFF;
            State result = OFF;
            for (Condition condition : conditions) {
                State match = condition.matches(level, voltage);
                if (match == ON) return requireAccOn && accOn == null ? UNKNOWN : ON;
                if (match == UNKNOWN) result = UNKNOWN;
            }
            return result;
        }
    }

    public record Condition(Set<Integer> levels, Double minimumVoltage) {
        public Condition {
            levels = Set.copyOf(levels);
        }

        private State matches(Integer level, Double voltage) {
            if (level != null && !levels.contains(level)) return OFF;
            if (minimumVoltage != null && voltage != null && voltage < minimumVoltage) return OFF;
            if (level == null || (minimumVoltage != null && voltage == null)) return UNKNOWN;
            return ON;
        }
    }
}

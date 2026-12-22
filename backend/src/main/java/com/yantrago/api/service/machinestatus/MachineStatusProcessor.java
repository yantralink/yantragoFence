package com.yantrago.api.service.machinestatus;

import com.yantrago.api.dto.machine.MachineStatusSnapshot;
import com.yantrago.api.service.BatteryStateAlertService;
import com.yantrago.api.service.CanonicalAlertService;
import com.yantrago.api.service.DeviceResolverService.DeviceInfo;
import com.yantrago.api.service.TimeProvider;
import com.yantrago.api.service.machinestatus.MachineStatusRules.Decision;
import com.yantrago.api.service.machinestatus.MachineStatusRules.State;
import com.yantrago.api.service.machinestatus.StatusDevice.Inputs;
import com.yantrago.api.service.machinestatus.StatusDevice.Windows;
import com.yantrago.shared.queue.TelemetryMessage;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.function.Consumer;
import java.util.stream.Collectors;

import static com.yantrago.api.service.BatteryStateAlertService.ALERT_TYPE_FAULT;

/** One device lock covers latest inputs, decisions, incident writes and the canonical outbox. */
@Service
@ConditionalOnProperty(name = "machine-status.processing-enabled", havingValue = "true")
public class MachineStatusProcessor {
    private final StatusDeviceRepository devices;
    private final MachineStatusRuleStore store;
    private final BatteryStateAlertService legacy;
    private final CanonicalAlertService alerts;
    private final TimeProvider time;
    private final TransactionTemplate transaction;
    private final Set<UUID> pilot;
    private final String pilotIds;
    private final Windows windows;

    public MachineStatusProcessor(StatusDeviceRepository devices, MachineStatusRuleStore store,
            BatteryStateAlertService legacy, CanonicalAlertService alerts, TimeProvider time,
            PlatformTransactionManager manager, @Value("${machine-status.server-machines:}") Set<UUID> pilot,
            @Value("${machine-status.battery-ttl:PT15M}") Duration battery,
            @Value("${machine-status.voltage-ttl:PT15M}") Duration voltage,
            @Value("${machine-status.acc-ttl:PT15M}") Duration acc) {
        this.devices = devices;
        this.store = store;
        this.legacy = legacy;
        this.alerts = alerts;
        this.time = time;
        this.transaction = new TransactionTemplate(manager);
        this.pilot = Set.copyOf(pilot);
        this.pilotIds = pilot.stream().map(UUID::toString).collect(Collectors.joining(","));
        this.windows = new Windows(battery, voltage, acc);
    }

    public record Committed(DeviceInfo binding, Double battery, Double voltage, Boolean acc,
                            Boolean charging, Integer gsm, String relay, MachineStatusSnapshot status) {}

    record Update(UUID machineId, UUID deviceId, MachineStatusSnapshot status) {}

    private record Baseline(Boolean last, boolean pending) {}

    Committed ingest(TelemetryMessage packet, Consumer<DeviceInfo> persistHistory) {
        return ingest(packet, persistHistory, ignored -> {});
    }

    public Committed ingest(TelemetryMessage packet, Consumer<DeviceInfo> persistHistory,
                            Consumer<DeviceInfo> persistRelay) {
        return transaction.execute(tx -> {
            StatusDevice device = devices.lock(packet.getDeviceId());
            if (device == null) return null;
            if (device.boundAt() != null && (packet.getTimestamp() == null
                    || packet.getTimestamp().isBefore(device.boundAt()))) return null;
            DeviceInfo binding = new DeviceInfo(device.org(), device.machine(), device.imei());
            persistHistory.accept(binding);
            Instant now = time.clock().instant().truncatedTo(ChronoUnit.MICROS);
            var accepted = device.accepted(packet, now);
            if (accepted == null) return null;
            MachineStatusSnapshot snapshot = null;
            if (accepted.getFencingState() != null) persistRelay.accept(binding);
            if (accepted.getBattery() != null || accepted.getVoltage() != null || accepted.getIgnitionOn() != null) {
                snapshot = apply(device, device.merge(accepted), accepted, now);
            } else if (accepted.getCharging() != null || accepted.getGsmSignal() != null
                    || accepted.getFencingState() != null) {
                devices.save(device, device.inputs(), device.previous(), device.lastFault(), device.pending(),
                        device.serverOwned(), device.evaluatedAt(), device.nextExpiry(), accepted);
            } else if (device.nextExpiry() != null && !device.nextExpiry().isAfter(now)) {
                snapshot = apply(device, device.inputs(), null, now);
            } else return null;
            return new Committed(binding, accepted.getBattery(), accepted.getVoltage(), accepted.getIgnitionOn(),
                    accepted.getCharging(), accepted.getGsmSignal(), accepted.getFencingState(), snapshot);
        });
    }

    private MachineStatusSnapshot apply(StatusDevice device, Inputs inputs, TelemetryMessage packet, Instant now) {
        MachineStatusRules rules = store.current().orElse(null);
        if (rules != null && device.previous().rulesVersion() > rules.version()) {
            throw new IllegalStateException("Local BR05 rules are behind persisted version");
        }
        boolean owns = device.machine() != null && pilot.contains(device.machine());
        Decision decision = inputs.evaluate(rules, now, windows);
        Baseline baseline;
        if (owns) {
            Instant observed = packet == null ? null : packet.getTimestamp();
            baseline = transition(device, inputs, rules, decision, now,
                    observed == null || observed.isAfter(now) ? now : observed);
        } else {
            if (device.serverOwned()) reconcileLegacy(device, now);
            if (packet != null && inputs.battery() != device.inputs().battery()) {
                Double previous = device.boundAt() != null && device.inputs().battery().at() == null
                        ? null : device.inputs().battery().value();
                legacy.evaluate(device.org(), device.machine(), previous,
                        inputs.battery().value(), inputs.battery().at());
            }
            Boolean last = decision.fenceFault() == State.UNKNOWN ? device.lastFault()
                    : Boolean.valueOf(decision.fenceFault() == State.ON);
            baseline = new Baseline(last, false);
        }
        Instant expiry = inputs.nextExpiry(now, windows);
        long revision = devices.save(device, inputs, decision, baseline.last(), baseline.pending(), owns,
                now, expiry, packet);
        if (!owns) return MachineStatusSnapshot.legacy(inputs.battery().value(), revision,
                inputs.battery().at(), device.boundAt());
        return MachineStatusSnapshot.calculated(decision.fenceFault(), decision.charging(),
                decision.rulesVersion(), revision, now, expiry, device.boundAt());
    }

    private Baseline transition(StatusDevice device, Inputs inputs, MachineStatusRules rules,
                               Decision decision, Instant now, Instant observed) {
        Boolean last = device.lastFault();
        boolean pending = device.pending();
        if (rules == null) return new Baseline(last, pending);
        if (!device.serverOwned() || rules.version() != device.previous().rulesVersion()) {
            State before = device.inputs().evaluate(rules, now, windows).fenceFault();
            if (before != State.UNKNOWN) {
                last = before == State.ON;
                reconcile(device, last, now);
                pending = false;
            } else if (device.evaluatedAt() != null) {
                // Stale values cannot drive an incident. Only mark a possible rule-only entry
                // for silent reconciliation once a fresh report confirms it.
                var prior = device.inputs();
                pending = rules.evaluate(prior.battery().value(), prior.voltage().value(),
                        prior.acc().value()).fenceFault() == State.ON;
            }
        }
        if (decision.fenceFault() == State.UNKNOWN) return new Baseline(last, pending);
        boolean fault = decision.fenceFault() == State.ON;
        if (pending && fault) {
            alerts.reconcileFenceFault(device.org(), device.machine(), now, inputs.battery().value());
        } else if (fault && Boolean.FALSE.equals(last)) {
            if (alerts.processAlertEvent(device.machine(), ALERT_TYPE_FAULT, "WARNING",
                    "Fence fault detected", observed, inputs.battery().value(), "PERCENT", null) == null) {
                throw new IllegalStateException("Machine missing during fault transition");
            }
        } else if (!fault && !Boolean.FALSE.equals(last)) {
            alerts.resolveIncidentSilently(device.org(), device.machine(), ALERT_TYPE_FAULT, "Fault cleared");
        }
        return new Baseline(fault, false);
    }

    private void reconcileLegacy(StatusDevice device, Instant now) {
        Double level = device.inputs().battery().fresh(now, windows.battery());
        if (level != null) reconcile(device, BatteryStateAlertService.isFault(level), now);
    }

    private void reconcile(StatusDevice device, boolean fault, Instant now) {
        if (fault) {
            alerts.reconcileFenceFault(device.org(), device.machine(), now, device.inputs().battery().value());
        } else {
            alerts.resolveIncidentSilently(device.org(), device.machine(), ALERT_TYPE_FAULT,
                    "Fault cleared (configuration reconciliation)");
        }
    }

    List<UUID> due(UUID cursor, int size) {
        long version = store.current().map(MachineStatusRules::version).orElse(0L);
        return devices.due(time.clock().instant(), version, pilotIds, cursor, size);
    }

    StatusDeviceRepository.Backlog backlog() {
        long version = store.current().map(MachineStatusRules::version).orElse(0L);
        return devices.backlog(time.clock().instant(), version, pilotIds);
    }

    Update reconcileDue(UUID id) {
        return transaction.execute(tx -> {
            StatusDevice current = devices.lock(id, true);
            if (current == null) return null;
            Instant now = time.clock().instant().truncatedTo(ChronoUnit.MICROS);
            boolean owns = current.machine() != null && pilot.contains(current.machine());
            long version = store.current().map(MachineStatusRules::version).orElse(0L);
            boolean expired = current.nextExpiry() != null && !current.nextExpiry().isAfter(now);
            if (expired || owns != current.serverOwned() || version != current.previous().rulesVersion()) {
                var snapshot = apply(current, current.inputs(), null, now);
                if (current.machine() != null && (owns || current.serverOwned())
                        && snapshot.revision() > current.revision()) {
                    return new Update(current.machine(), id, snapshot);
                }
            }
            return null;
        });
    }
}

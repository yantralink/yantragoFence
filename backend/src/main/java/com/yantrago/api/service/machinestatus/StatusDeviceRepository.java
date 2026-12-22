package com.yantrago.api.service.machinestatus;

import com.yantrago.api.service.machinestatus.MachineStatusRules.Decision;
import com.yantrago.api.service.machinestatus.MachineStatusRules.State;
import com.yantrago.api.service.machinestatus.StatusDevice.Inputs;
import com.yantrago.api.service.machinestatus.StatusDevice.Reading;
import com.yantrago.shared.queue.TelemetryMessage;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Objects;
import java.util.UUID;

@Repository
class StatusDeviceRepository {
    private final JdbcTemplate jdbc;

    StatusDeviceRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    StatusDevice lock(UUID id) {
        return lock(id, false);
    }

    StatusDevice lock(UUID id, boolean skipBusy) {
        String select = """
                SELECT d.id,d.organization_id,d.machine_id,d.imei,d.status_bound_at,
                  d.battery_pct,d.battery_observed_at,d.voltage,d.voltage_observed_at,
                  d.ignition_on,d.ignition_updated_at,d.status_fault,d.status_charging,
                  d.status_last_fault,d.status_server_owned,d.status_revision,
                  d.status_rules_version,d.status_evaluated_at,d.status_pending_reconcile,d.status_next_expiry,
                  d.charging_observed_at,d.gsm_observed_at,d.relay_observed_at
                FROM devices d WHERE d.id=? AND d.organization_id IS NOT NULL
                  AND (d.machine_id IS NULL OR EXISTS (
                    SELECT 1 FROM machines m WHERE m.id=d.machine_id AND m.organization_id=d.organization_id
                    FOR SHARE OF m))
                FOR UPDATE OF d
                """;
        return jdbc.query(select + (skipBusy ? " SKIP LOCKED" : ""), rs -> rs.next() ? read(rs) : null, id);
    }

    private StatusDevice read(ResultSet rs) throws SQLException {
        Inputs inputs = new Inputs(
                new Reading<>(rs.getObject("battery_pct", Double.class), time(rs, "battery_observed_at")),
                new Reading<>(rs.getObject("voltage", Double.class), time(rs, "voltage_observed_at")),
                new Reading<>(rs.getObject("ignition_on", Boolean.class), time(rs, "ignition_updated_at")));
        Decision previous = new Decision(rs.getLong("status_rules_version"),
                State.valueOf(rs.getString("status_fault")), State.valueOf(rs.getString("status_charging")));
        return new StatusDevice(rs.getObject("id", UUID.class), rs.getObject("organization_id", UUID.class),
                rs.getObject("machine_id", UUID.class), rs.getString("imei"), time(rs, "status_bound_at"),
                inputs, previous, rs.getObject("status_last_fault", Boolean.class),
                rs.getBoolean("status_server_owned"), rs.getLong("status_revision"), time(rs, "status_evaluated_at"),
                rs.getBoolean("status_pending_reconcile"), time(rs, "status_next_expiry"),
                time(rs, "charging_observed_at"), time(rs, "gsm_observed_at"), time(rs, "relay_observed_at"));
    }

    long save(StatusDevice device, Inputs inputs, Decision decision, Boolean last, boolean pending, boolean owns,
              Instant now, Instant expiry, TelemetryMessage packet) {
        boolean changed = now != null && (device.evaluatedAt() == null || owns != device.serverOwned()
                || !decision.equals(device.previous()) || !Objects.equals(expiry, device.nextExpiry())
                || (!owns && inputs.battery() != device.inputs().battery()));
        long revision = device.revision() + (changed ? 1 : 0);
        Timestamp observed = packet == null ? null : stamp(packet.getTimestamp());
        jdbc.update("""
                UPDATE devices SET battery_pct=?, battery_observed_at=?, voltage=?, voltage_observed_at=?,
                  ignition_on=?, ignition_updated_at=?, status_fault=?, status_charging=?, status_last_fault=?,
                  status_server_owned=?, status_rules_version=?, status_revision=?, status_evaluated_at=?,
                  status_next_expiry=?, status_pending_reconcile=?,
                  charging=coalesce(?,charging), gsm_signal=coalesce(?,gsm_signal),
                  charging_observed_at=coalesce(?,charging_observed_at), gsm_observed_at=coalesce(?,gsm_observed_at),
                  relay_observed_at=coalesce(?,relay_observed_at),
                  last_telemetry_at=greatest(last_telemetry_at,?), updated_at=now()
                WHERE id=? AND organization_id=?
                """, inputs.battery().value(), stamp(inputs.battery().at()), inputs.voltage().value(),
                stamp(inputs.voltage().at()), inputs.acc().value(), stamp(inputs.acc().at()),
                decision.fenceFault().name(), decision.charging().name(), last, owns, decision.rulesVersion(),
                revision, stamp(now), stamp(expiry),
                pending, packet == null ? null : packet.getCharging(), packet == null ? null : packet.getGsmSignal(),
                packet != null && packet.getCharging() != null ? observed : null,
                packet != null && packet.getGsmSignal() != null ? observed : null,
                packet != null && packet.getFencingState() != null ? observed : null,
                observed, device.id(), device.org());
        return revision;
    }

    private static final String DUE = """
                FROM devices WHERE organization_id IS NOT NULL AND (
                  status_next_expiry <= ?
                  OR (status_evaluated_at IS NOT NULL AND (status_rules_version < ?
                      OR (? = 0 AND status_rules_version > 0)))
                  OR (status_server_owned AND NOT (machine_id = ANY(string_to_array(?, ',')::uuid[])))
                  OR (NOT status_server_owned AND machine_id = ANY(string_to_array(?, ',')::uuid[]))
                )
                """;

    List<UUID> due(Instant now, long version, String pilotIds, UUID after, int limit) {
        return jdbc.queryForList("SELECT id " + DUE + " AND id > ? ORDER BY id LIMIT ?",
                UUID.class, stamp(now), version, version, pilotIds, pilotIds, after, limit);
    }

    record Backlog(long pending, Instant oldest) {}

    Backlog backlog(Instant now, long version, String pilotIds) {
        return jdbc.queryForObject("SELECT count(*), min(status_next_expiry) AS oldest " + DUE,
                (rs, row) -> new Backlog(rs.getLong(1), time(rs, "oldest")),
                stamp(now), version, version, pilotIds, pilotIds);
    }

    private static Instant time(ResultSet rs, String column) throws SQLException {
        Timestamp value = rs.getTimestamp(column);
        return value == null ? null : value.toInstant();
    }

    private static Timestamp stamp(Instant value) {
        return value == null ? null : Timestamp.from(value);
    }
}

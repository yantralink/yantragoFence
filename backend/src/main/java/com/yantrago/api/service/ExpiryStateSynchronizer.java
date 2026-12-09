package com.yantrago.api.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Keeps expiry detection cycles aligned with devices.sim_expiry_date.
 */
@Component
public class ExpiryStateSynchronizer {

    private static final Logger log = LoggerFactory.getLogger(ExpiryStateSynchronizer.class);
    private static final String ALERT_TYPE = "SIM_EXPIRY";

    private final JdbcTemplate jdbcTemplate;
    private final CanonicalAlertService canonicalAlertService;
    private final int batchSize;

    public ExpiryStateSynchronizer(JdbcTemplate jdbcTemplate,
                                    CanonicalAlertService canonicalAlertService,
                                    @Value("${alert.expiry.batch-size:100}") int batchSize) {
        this.jdbcTemplate = jdbcTemplate;
        this.canonicalAlertService = canonicalAlertService;
        this.batchSize = batchSize;
    }

    @Transactional
    public void syncDeviceExpiryStates(LocalDateTime now) {
        int inserted = jdbcTemplate.update(
                "INSERT INTO expiry_detection_state (organization_id, device_id, machine_id, " +
                        "recharge_id, valid_until, cycle_key) " +
                        "SELECT d.organization_id, d.id, d.machine_id, " +
                        "  (SELECT r.id FROM recharges r " +
                        "   WHERE r.device_id = d.id AND r.valid_until IS NOT NULL " +
                        "     AND (r.valid_until AT TIME ZONE 'Asia/Kolkata')::date = d.sim_expiry_date " +
                        "   ORDER BY r.recharged_at DESC LIMIT 1), " +
                        "  ((d.sim_expiry_date::text || ' 23:59:59')::timestamp " +
                        "    AT TIME ZONE 'Asia/Kolkata'), " +
                        "  d.id::text || ':' || d.sim_expiry_date::text " +
                        "FROM devices d " +
                        "WHERE d.sim_expiry_date IS NOT NULL " +
                        "  AND d.organization_id IS NOT NULL " +
                        "  AND NOT EXISTS (SELECT 1 FROM expiry_detection_state e " +
                        "    WHERE e.device_id = d.id " +
                        "      AND (e.valid_until AT TIME ZONE 'Asia/Kolkata')::date = d.sim_expiry_date) " +
                        "ON CONFLICT (cycle_key) DO NOTHING"
        );
        if (inserted > 0) {
            log.debug("Created {} device SIM expiry states", inserted);
        }

        List<Map<String, Object>> staleRows = jdbcTemplate.queryForList(
                "SELECT e.id, e.organization_id, e.device_id, e.machine_id, e.alert_open, " +
                        "d.sim_expiry_date " +
                        "FROM expiry_detection_state e " +
                        "JOIN devices d ON d.id = e.device_id " +
                        "WHERE e.resolved_at IS NULL " +
                        "  AND (d.sim_expiry_date IS NULL " +
                        "    OR (e.valid_until AT TIME ZONE 'Asia/Kolkata')::date <> d.sim_expiry_date) " +
                        "ORDER BY e.id LIMIT ?",
                batchSize
        );

        for (Map<String, Object> row : staleRows) {
            resolveStateAsRenewed(
                    (UUID) row.get("id"),
                    (UUID) row.get("organization_id"),
                    (UUID) row.get("device_id"),
                    (UUID) row.get("machine_id"),
                    Boolean.TRUE.equals(row.get("alert_open")),
                    toLocalDate(row.get("sim_expiry_date")),
                    now
            );
        }
    }

    @Transactional
    public void resolveStateAsRenewed(UUID stateId,
                                       UUID organizationId,
                                       UUID deviceId,
                                       UUID machineId,
                                       boolean alertOpen,
                                       LocalDate currentExpiryDate,
                                       LocalDateTime now) {
        int updated = jdbcTemplate.update(
                "UPDATE expiry_detection_state SET resolved_at = ?, alert_open = FALSE " +
                        "WHERE id = ? AND resolved_at IS NULL",
                now, stateId
        );
        if (updated == 0) {
            return;
        }

        if (alertOpen && machineId != null) {
            String message = currentExpiryDate != null
                    ? "SIM recharged — expiry moved to " + currentExpiryDate
                    : "SIM expiry cleared";
            canonicalAlertService.resolveIncident(organizationId, machineId, ALERT_TYPE, message);
        }
        log.info("Resolved stale SIM expiry cycle state={} device={}", stateId, deviceId);
    }

    private LocalDate toLocalDate(Object value) {
        if (value instanceof java.sql.Date sqlDate) {
            return sqlDate.toLocalDate();
        }
        if (value instanceof LocalDate localDate) {
            return localDate;
        }
        return null;
    }
}

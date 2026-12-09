package com.yantrago.api.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.yantrago.api.model.Alert;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Bounded multi-instance-safe expiry milestone scheduler.
 *
 * Tracks SIM recharge expiry and fires alerts at configurable milestones
 * (e.g. 7 days, 3 days, 1 day before expiry, and on expiry day).
 *
 * Expiry-cycle identity: one alert per (device, valid_until) cycle.
 * Renewal cancellation: an advanced effective expiry resolves any open expiry
 * alert for the same device.
 * No-recipient behavior: alerts are created regardless of recipient
 * availability (delivery is Phase 3).
 *
 * Per notification plan Phase 2: scheduler restarts do not duplicate reminders.
 */
@Component
public class ExpiryDetectionScheduler {

    private static final Logger log = LoggerFactory.getLogger(ExpiryDetectionScheduler.class);
    private static final String ALERT_TYPE = "SIM_EXPIRY";
    private static final ZoneId CUSTOMER_ZONE = ZoneId.of("Asia/Kolkata");

    private final JdbcTemplate jdbcTemplate;
    private final CanonicalAlertService canonicalAlertService;
    private final ExpiryStateSynchronizer expiryStateSynchronizer;
    private final ObjectMapper objectMapper;
    private final TimeProvider timeProvider;
    private final TransactionTemplate transactionTemplate;

    private final int batchSize;
    private final int leaseSeconds;
    private final int[] milestoneDays;

    public ExpiryDetectionScheduler(JdbcTemplate jdbcTemplate,
                                      CanonicalAlertService canonicalAlertService,
                                      ExpiryStateSynchronizer expiryStateSynchronizer,
                                      ObjectMapper objectMapper,
                                      TimeProvider timeProvider,
                                      PlatformTransactionManager transactionManager,
                                      @Value("${alert.expiry.batch-size:100}") int batchSize,
                                      @Value("${alert.expiry.lease-seconds:30}") int leaseSeconds,
                                      @Value("${alert.expiry.milestones-days:7,3,1,0}") String milestonesStr) {
        this.jdbcTemplate = jdbcTemplate;
        this.canonicalAlertService = canonicalAlertService;
        this.expiryStateSynchronizer = expiryStateSynchronizer;
        this.objectMapper = objectMapper;
        this.timeProvider = timeProvider;
        this.transactionTemplate = new TransactionTemplate(transactionManager);
        this.batchSize = batchSize;
        this.leaseSeconds = leaseSeconds;
        this.milestoneDays = Arrays.stream(milestonesStr.split(","))
                .map(String::trim)
                .mapToInt(Integer::parseInt)
                .toArray();
    }

    /**
     * Runs every 5 minutes (configurable). Claims a batch of expiry states to
     * evaluate and fires milestone alerts.
     */
    @Scheduled(fixedDelayString = "${alert.expiry.check-interval-ms:300000}")
    public void detectExpiryMilestones() {
        LocalDateTime now = timeProvider.now();

        // First, align expiry cycles with the current device expiry dates
        expiryStateSynchronizer.syncDeviceExpiryStates(now);

        // Claim a batch of unresolved expiry states to evaluate
        List<UUID> stateIds = claimExpiryStatesToEvaluate(now);
        if (stateIds.isEmpty()) {
            return;
        }

        log.debug("Expiry detection: claimed {} states to evaluate", stateIds.size());

        for (UUID stateId : stateIds) {
            try {
                transactionTemplate.executeWithoutResult(status -> evaluateExpiryState(stateId, now));
            } catch (Exception e) {
                log.error("Expiry detection failed for state={}: {}", stateId, e.getMessage(), e);
            }
        }
    }

    /**
     * Claims a batch of unresolved expiry states using CTE with ORDER BY +
     * SKIP LOCKED + lease for multi-instance safety. Orders by
     * last_evaluated_at (NULLS FIRST) so never-evaluated states are
     * prioritised.
     */
    private List<UUID> claimExpiryStatesToEvaluate(LocalDateTime now) {
        LocalDateTime leaseUntil = now.plusSeconds(leaseSeconds);

        return jdbcTemplate.queryForList(
                "WITH claimable AS (" +
                        "  SELECT id FROM expiry_detection_state" +
                        "  WHERE resolved_at IS NULL" +
                        "    AND (claim_lease_until IS NULL OR claim_lease_until <= ?)" +
                        "  ORDER BY last_evaluated_at NULLS FIRST" +
                        "  LIMIT ?" +
                        "  FOR UPDATE SKIP LOCKED" +
                        ") UPDATE expiry_detection_state SET claim_lease_until = ?" +
                        "  FROM claimable WHERE expiry_detection_state.id = claimable.id" +
                        "  RETURNING expiry_detection_state.id",
                UUID.class,
                now, batchSize, leaseUntil
        );
    }

    /**
     * Evaluates a single expiry state for milestone firing.
     *
     * For each milestone day (e.g. 7, 3, 1, 0):
     * - If days until expiry == milestone day and milestone not yet fired -> fire alert
     * - If expiry has passed (days < 0) and not yet resolved -> resolve and mark expired
     */
    private void evaluateExpiryState(UUID stateId, LocalDateTime now) {
        Map<String, Object> row;
        try {
            row = jdbcTemplate.queryForMap(
                    "SELECT e.id, e.organization_id, e.device_id, e.machine_id, e.recharge_id, " +
                            "e.valid_until AT TIME ZONE 'UTC' AS valid_until_utc, " +
                            "e.milestones_fired, e.alert_open, e.alert_id, e.resolved_at, " +
                            "d.sim_expiry_date " +
                            "FROM expiry_detection_state e " +
                            "JOIN devices d ON d.id = e.device_id " +
                            "WHERE e.id = ?",
                    stateId
            );
        } catch (Exception e) {
            log.debug("Expiry state {} not found", stateId);
            return;
        }

        UUID orgId = (UUID) row.get("organization_id");
        UUID deviceId = (UUID) row.get("device_id");
        UUID machineId = (UUID) row.get("machine_id");
        java.sql.Timestamp validUntilTs = (java.sql.Timestamp) row.get("valid_until_utc");
        String milestonesFiredJson = row.get("milestones_fired").toString();
        boolean alertOpen = Boolean.TRUE.equals(row.get("alert_open"));

        if (validUntilTs == null) {
            return;
        }

        LocalDate expiryDate = customerDate(validUntilTs.toLocalDateTime());
        LocalDate currentExpiryDate = sqlDateToLocalDate(row.get("sim_expiry_date"));
        if (!expiryDate.equals(currentExpiryDate)) {
            expiryStateSynchronizer.resolveStateAsRenewed(stateId, orgId, deviceId, machineId,
                    alertOpen, currentExpiryDate, now);
            return;
        }

        LocalDate evaluationDate = customerDate(now);
        long daysUntilExpiry = ChronoUnit.DAYS.between(evaluationDate, expiryDate);

        // Parse fired milestones
        List<Integer> firedMilestones = parseMilestones(milestonesFiredJson);

        // Check if expiry has passed
        if (daysUntilExpiry < 0) {
            // Expired — resolve if alert is open
            if (alertOpen && machineId != null) {
                canonicalAlertService.resolveIncident(orgId, machineId, ALERT_TYPE,
                        "SIM plan expired");
            }
            jdbcTemplate.update(
                    "UPDATE expiry_detection_state SET resolved_at = ?, alert_open = FALSE, " +
                            "last_evaluated_at = ? WHERE id = ?",
                    now, now, stateId
            );
            log.info("SIM expired for device={} ({} days ago)", deviceId, -daysUntilExpiry);
            return;
        }

        // Check milestones
        for (int milestone : milestoneDays) {
            if (daysUntilExpiry == milestone && !firedMilestones.contains(milestone)) {
                // Fire milestone alert
                String message;
                String severity;
                if (milestone == 0) {
                    message = "SIM plan expires today";
                    severity = "CRITICAL";
                } else if (milestone <= 1) {
                    message = String.format("SIM plan expires in %d day", milestone);
                    severity = "CRITICAL";
                } else if (milestone <= 3) {
                    message = String.format("SIM plan expires in %d days", milestone);
                    severity = "WARNING";
                } else {
                    message = String.format("SIM plan expires in %d days", milestone);
                    severity = "INFO";
                }

                if (machineId != null) {
                    Alert alert = canonicalAlertService.processAlertEvent(
                            machineId,
                            ALERT_TYPE,
                            severity,
                            message,
                            now.toInstant(ZoneOffset.UTC),
                            (double) daysUntilExpiry,
                            "days",
                            null // scheduler source — no external source event ID
                    );
                    if (alert != null) {
                        firedMilestones.add(milestone);
                        jdbcTemplate.update(
                                "UPDATE expiry_detection_state SET milestones_fired = ?::jsonb, " +
                                        "alert_open = TRUE, alert_id = ?, last_evaluated_at = ? " +
                                        "WHERE id = ?",
                                milestonesToJson(firedMilestones), alert.getId(), now, stateId
                        );
                        log.info("Fired SIM_EXPIRY milestone {}d for device={} machine={}",
                                milestone, deviceId, machineId);
                    }
                }
                break; // Only fire one milestone per evaluation cycle
            }
        }

        // Update last evaluated time
        jdbcTemplate.update(
                "UPDATE expiry_detection_state SET last_evaluated_at = ? WHERE id = ?",
                now, stateId
        );
    }

    private LocalDate customerDate(LocalDateTime utcDateTime) {
        return utcDateTime.atZone(ZoneOffset.UTC)
                .withZoneSameInstant(CUSTOMER_ZONE)
                .toLocalDate();
    }

    private LocalDate sqlDateToLocalDate(Object value) {
        if (value instanceof java.sql.Date sqlDate) {
            return sqlDate.toLocalDate();
        }
        if (value instanceof LocalDate localDate) {
            return localDate;
        }
        return null;
    }

    @SuppressWarnings("unchecked")
    private List<Integer> parseMilestones(String json) {
        try {
            return objectMapper.readValue(json, ArrayList.class);
        } catch (Exception e) {
            return new ArrayList<>();
        }
    }

    private String milestonesToJson(List<Integer> milestones) {
        try {
            return objectMapper.writeValueAsString(milestones);
        } catch (Exception e) {
            return "[]";
        }
    }
}

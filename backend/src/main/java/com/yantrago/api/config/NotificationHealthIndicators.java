package com.yantrago.api.config;

import com.yantrago.api.service.NotificationMetrics;
import org.springframework.amqp.rabbit.core.RabbitAdmin;
import org.springframework.boot.actuate.health.Health;
import org.springframework.boot.actuate.health.HealthIndicator;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.Properties;

/**
 * Health indicators for notification pipeline (Phase 6).
 *
 * Per notification plan N11:
 * - "Configure alerts for sustained backlog/DLQ growth"
 * - "Keep provider outages distinct from machine offline incidents"
 *
 * Exposes health details at /actuator/health/notification-queue and
 * /actuator/health/push-delivery.
 */
@Component
public class NotificationHealthIndicators {

    /**
     * Notification queue depth health indicator.
     * Reports DOWN if the queue depth exceeds a threshold (sustained backlog).
     */
    @Component("notification-queue")
    public static class NotificationQueueHealthIndicator implements HealthIndicator {
        private final RabbitAdmin rabbitAdmin;
        private final NotificationMetrics notificationMetrics;
        private static final int QUEUE_DEPTH_WARNING = 1000;
        private static final int QUEUE_DEPTH_CRITICAL = 5000;

        public NotificationQueueHealthIndicator(RabbitAdmin rabbitAdmin,
                                                  NotificationMetrics notificationMetrics) {
            this.rabbitAdmin = rabbitAdmin;
            this.notificationMetrics = notificationMetrics;
        }

        @Override
        public Health health() {
            try {
                Properties props = rabbitAdmin.getQueueProperties("yantrago.notification.queue");
                if (props == null) {
                    return Health.unknown().withDetail("error", "Queue not found").build();
                }
                Number messageCount = (Number) props.get(RabbitAdmin.QUEUE_MESSAGE_COUNT);
                Number consumerCount = (Number) props.get(RabbitAdmin.QUEUE_CONSUMER_COUNT);

                // SIG 27: record queue depth metric for monitoring
                if (messageCount != null) {
                    notificationMetrics.recordQueueDepth(messageCount.intValue());
                }

                Health.Builder builder = Health.up();
                if (messageCount != null && messageCount.longValue() > QUEUE_DEPTH_CRITICAL) {
                    builder = Health.down();
                } else if (messageCount != null && messageCount.longValue() > QUEUE_DEPTH_WARNING) {
                    builder = Health.up().withDetail("warning", "Queue depth above warning threshold");
                }

                return builder
                        .withDetail("queueDepth", messageCount != null ? messageCount.longValue() : -1)
                        .withDetail("consumers", consumerCount != null ? consumerCount.intValue() : 0)
                        .withDetail("warningThreshold", QUEUE_DEPTH_WARNING)
                        .withDetail("criticalThreshold", QUEUE_DEPTH_CRITICAL)
                        .build();
            } catch (Exception e) {
                return Health.down()
                        .withDetail("error", "Cannot reach RabbitMQ: " + e.getMessage())
                        .build();
            }
        }
    }

    /**
     * Push delivery health indicator.
     * Reports DOWN if there are too many failed push jobs or stale pending jobs.
     */
    @Component("push-delivery")
    public static class PushDeliveryHealthIndicator implements HealthIndicator {
        private final JdbcTemplate jdbcTemplate;
        // Counts failures in a recent window, NOT all-time: FAILED is a
        // terminal status, so the all-time count grows forever with normal
        // device churn (uninstalled apps, dead FCM tokens) and once it
        // crossed the threshold health stayed DOWN permanently — masking
        // real outages and failing every CI deploy verification.
        private static final int RECENT_FAILED_WARNING = 100;
        private static final int PENDING_STALE_WARNING = 200;

        public PushDeliveryHealthIndicator(JdbcTemplate jdbcTemplate) {
            this.jdbcTemplate = jdbcTemplate;
        }

        @Override
        public Health health() {
            try {
                Integer recentFailedCount = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM push_delivery_jobs WHERE status = 'FAILED' " +
                                "AND last_attempt_at > now() - interval '1 hour'",
                        Integer.class);
                Integer stalePending = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM push_delivery_jobs WHERE status = 'PENDING' " +
                                "AND next_attempt_at < now() - interval '1 hour'",
                        Integer.class);

                Health.Builder builder = Health.up();
                if (recentFailedCount != null && recentFailedCount > RECENT_FAILED_WARNING) {
                    builder = Health.down();
                } else if (stalePending != null && stalePending > PENDING_STALE_WARNING) {
                    builder = Health.up().withDetail("warning", "Stale pending jobs above threshold");
                }

                return builder
                        .withDetail("recentFailedJobs", recentFailedCount != null ? recentFailedCount : -1)
                        .withDetail("stalePendingJobs", stalePending != null ? stalePending : -1)
                        .withDetail("recentFailedWarningThreshold", RECENT_FAILED_WARNING)
                        .withDetail("recentFailureWindow", "1 hour")
                        .withDetail("stalePendingWarningThreshold", PENDING_STALE_WARNING)
                        .build();
            } catch (Exception e) {
                // If the table doesn't exist (e.g. migration not run), report unknown
                return Health.unknown()
                        .withDetail("error", "Cannot query push_delivery_jobs: " + e.getMessage())
                        .build();
            }
        }
    }
}

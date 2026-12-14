package com.yantrago.api.config;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentMatchers;
import org.springframework.boot.actuate.health.Status;
import org.springframework.jdbc.core.JdbcTemplate;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * The push-delivery health indicator must measure RECENT failure activity.
 * FAILED is a terminal status, so an all-time count grows forever with
 * normal device churn and once over the threshold health never recovered —
 * which was failing every CI deploy verification while the pipeline was
 * actually healthy.
 */
class PushDeliveryHealthIndicatorTest {

    private JdbcTemplate jdbcTemplate;
    private NotificationHealthIndicators.PushDeliveryHealthIndicator indicator;

    @BeforeEach
    void setUp() {
        jdbcTemplate = mock(JdbcTemplate.class);
        indicator = new NotificationHealthIndicators.PushDeliveryHealthIndicator(jdbcTemplate);
    }

    private void mockCounts(int recentFailed, int stalePending) {
        when(jdbcTemplate.queryForObject(contains("status = 'FAILED'"), eq(Integer.class)))
                .thenReturn(recentFailed);
        when(jdbcTemplate.queryForObject(contains("status = 'PENDING'"), eq(Integer.class)))
                .thenReturn(stalePending);
    }

    @Test
    @DisplayName("UP when few recent failures — even with huge all-time failure history")
    void up_withFewRecentFailures() {
        // Normal churn: old dead-token failures must not affect health.
        mockCounts(5, 0);
        assertEquals(Status.UP, indicator.health().getStatus());
    }

    @Test
    @DisplayName("DOWN when recent failures exceed threshold (sustained push outage)")
    void down_withManyRecentFailures() {
        mockCounts(150, 0);
        assertEquals(Status.DOWN, indicator.health().getStatus());
    }

    @Test
    @DisplayName("UP with warning when stale pending jobs exceed threshold")
    void upWithWarning_whenStalePendingHigh() {
        mockCounts(0, 250);
        var health = indicator.health();
        assertEquals(Status.UP, health.getStatus());
        assertEquals("Stale pending jobs above threshold", health.getDetails().get("warning"));
    }

    @Test
    @DisplayName("UNKNOWN when the table cannot be queried")
    void unknown_whenQueryFails() {
        when(jdbcTemplate.queryForObject(ArgumentMatchers.anyString(), eq(Integer.class)))
                .thenThrow(new RuntimeException("relation does not exist"));
        assertEquals(Status.UNKNOWN, indicator.health().getStatus());
    }
}

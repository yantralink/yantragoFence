package com.yantrago.api.service;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;

import java.util.UUID;

import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;

/**
 * Unit tests for NotificationPreferenceSeeder.
 *
 * Verifies: both default rows (IN_APP + PUSH) are inserted for the new user,
 * and a database failure never propagates — account creation must not fail
 * because preference seeding failed (missing rows are enabled-by-default).
 */
class NotificationPreferenceSeederTest {

    private JdbcTemplate jdbcTemplate;
    private NotificationPreferenceSeeder seeder;

    private final UUID userId = UUID.randomUUID();
    private final UUID orgId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        jdbcTemplate = mock(JdbcTemplate.class);
        seeder = new NotificationPreferenceSeeder(jdbcTemplate);
    }

    @Test
    @DisplayName("Seeds IN_APP and PUSH default rows for the new user")
    void seedDefaults_insertsBothChannelRows() {
        seeder.seedDefaults(userId, orgId);

        verify(jdbcTemplate, times(2)).update(anyString(), any(UUID.class), any(UUID.class));
        verify(jdbcTemplate).update(
                org.mockito.ArgumentMatchers.contains("'IN_APP'"),
                org.mockito.ArgumentMatchers.eq(userId),
                org.mockito.ArgumentMatchers.eq(orgId));
        verify(jdbcTemplate).update(
                org.mockito.ArgumentMatchers.contains("'PUSH'"),
                org.mockito.ArgumentMatchers.eq(userId),
                org.mockito.ArgumentMatchers.eq(orgId));
    }

    @Test
    @DisplayName("Database failure during seeding is swallowed and does not propagate")
    void seedDefaults_swallowsFailures() {
        when(jdbcTemplate.update(anyString(), any(UUID.class), any(UUID.class)))
                .thenThrow(new RuntimeException("db down"));

        assertDoesNotThrow(() -> seeder.seedDefaults(userId, orgId));
    }
}

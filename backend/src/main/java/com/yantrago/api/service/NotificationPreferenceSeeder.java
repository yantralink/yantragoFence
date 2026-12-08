package com.yantrago.api.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.UUID;

/**
 * Seeds default notification preference rows when a login account is created.
 *
 * Phase 7 introduced these rows so that staff users created through
 * UserService receive notifications without manual opt-in. Customer accounts
 * created through CustomerService bypassed that seeding, which left them with
 * no preference rows at all. Both creation paths share this seeder so the
 * rows stay consistent regardless of how the account was created.
 *
 * Seeding failures are logged but never block account creation — the backend
 * treats missing rows as enabled-by-default, so notification delivery is
 * unaffected even if seeding fails.
 */
@Component
public class NotificationPreferenceSeeder {

    private static final Logger log = LoggerFactory.getLogger(NotificationPreferenceSeeder.class);

    private final JdbcTemplate jdbcTemplate;

    public NotificationPreferenceSeeder(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    /**
     * Inserts the default IN_APP and PUSH preference rows for a new user.
     * Defaults: both channels enabled, no per-type overrides.
     */
    public void seedDefaults(UUID userId, UUID orgId) {
        try {
            jdbcTemplate.update(
                    "INSERT INTO notification_preferences (user_id, organization_id, channel, alert_type, is_enabled, push_enabled) " +
                            "VALUES (?, ?, 'IN_APP', NULL, true, true) ON CONFLICT DO NOTHING",
                    userId, orgId);
            jdbcTemplate.update(
                    "INSERT INTO notification_preferences (user_id, organization_id, channel, alert_type, is_enabled, push_enabled) " +
                            "VALUES (?, ?, 'PUSH', NULL, true, true) ON CONFLICT DO NOTHING",
                    userId, orgId);
            log.info("Created default notification preferences for user={} orgId={}", userId, orgId);
        } catch (Exception e) {
            log.warn("Failed to create default notification preferences for user={}: {}", userId, e.getMessage());
        }
    }
}

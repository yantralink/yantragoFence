package com.yantrago.api.repository;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.util.Optional;
import java.util.UUID;

@Repository
public class RecoveryAccountRepository {
    private final JdbcTemplate jdbc;

    public record Account(UUID userId, UUID organizationId, String phone, String passwordHash) {
        @Override
        public String toString() { return "Account[redacted]"; }
    }

    public RecoveryAccountRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    // Check ambiguity before eligibility: an inactive duplicate still makes the recipient ambiguous.
    private static final String LOOKUP = """
            WITH candidates AS (
                SELECT id, organization_id, phone, email, password_hash, is_active, is_locked
                FROM users WHERE phone IS NOT NULL
                  AND right(regexp_replace(phone, '[^0-9]', '', 'g'), 10) = ? LIMIT 2
            )
            SELECT u.id, u.organization_id, u.phone, u.email, u.password_hash, c.phone AS customer_phone
            FROM candidates u
            JOIN organizations o ON o.id = u.organization_id AND o.is_active
            JOIN customers c ON c.user_id = u.id AND c.organization_id = u.organization_id AND c.is_active
            JOIN user_roles ur ON ur.user_id = u.id
            JOIN roles r ON r.id = ur.role_id AND r.name = 'customer' AND r.is_system_role
                         AND r.organization_id IS NULL
            WHERE (SELECT count(*) FROM candidates) = 1 AND u.is_active AND NOT u.is_locked
              AND NOT EXISTS (SELECT 1 FROM user_roles x WHERE x.user_id = u.id AND x.role_id <> r.id)
              AND NOT EXISTS (SELECT 1 FROM users x WHERE x.email = u.email AND x.id <> u.id)
            LIMIT 2
            """;

    public Optional<Account> resolve(String phone) {
        return jdbc.query(LOOKUP, rs -> {
            if (!rs.next()) return Optional.empty();
            String login = rs.getString("email");
            if (!login.equals(login.strip()) || !matches(login, phone)
                    || !matches(rs.getString("phone"), phone)
                    || !matches(rs.getString("customer_phone"), phone)) return Optional.empty();
            Account account = new Account(rs.getObject("id", UUID.class), rs.getObject("organization_id", UUID.class),
                    phone, rs.getString("password_hash"));
            return rs.next() ? Optional.empty() : Optional.of(account);
        }, phone);
    }

    public Optional<Account> resolveBound(UUID userId, UUID organizationId) {
        // Keep the same query count for decoys and real resends without storing a decoy phone.
        String candidate = jdbc.query("""
                SELECT right(regexp_replace(phone, '[^0-9]', '', 'g'), 10)
                FROM users WHERE id = ? AND organization_id = ? AND phone IS NOT NULL
                """, (rs, i) -> rs.getString(1), userId, organizationId).stream().findFirst().orElse("no-match");
        return resolve(candidate).filter(a -> a.userId().equals(userId) && a.organizationId().equals(organizationId));
    }

    private boolean matches(String stored, String phone) {
        if (stored == null || !phone.matches("[6-9][0-9]{9}")) return false;
        String normalized = stored.replace(" ", "").replace("-", "");
        return normalized.equals(phone) || normalized.equals("+91" + phone);
    }
}

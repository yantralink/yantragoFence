package com.yantrago.api.repository;

import com.yantrago.api.repository.OtpIssuanceRepository.Challenge;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.util.Optional;
import java.util.UUID;

@Repository
@Transactional(propagation = Propagation.MANDATORY)
public class RecoveryCompletionRepository {
    private final JdbcTemplate jdbc;

    public RecoveryCompletionRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public Optional<String> otpHash(UUID id) {
        return jdbc.query("SELECT otp_hash FROM password_reset_challenges WHERE id = ?",
                (rs, i) -> rs.getString(1), id).stream().findFirst();
    }

    public int recordFailure(UUID id, int limit) {
        return jdbc.query("""
                UPDATE password_reset_challenges
                SET failed_attempts = failed_attempts + 1, updated_at = clock_timestamp(),
                    invalidated_at = CASE WHEN failed_attempts + 1 >= ? THEN clock_timestamp() END
                WHERE id = ? AND verified_at IS NULL AND invalidated_at IS NULL AND consumed_at IS NULL
                  AND expires_at > clock_timestamp() AND failed_attempts < ?
                RETURNING failed_attempts
                """, (rs, i) -> rs.getInt(1), limit, id, limit).stream().findFirst().orElse(0);
    }

    public boolean verify(UUID id, String tokenHash, int seconds) {
        return jdbc.update("""
                UPDATE password_reset_challenges SET verified_at = statement_timestamp(),
                    reset_token_hash = ?, reset_token_expires_at = statement_timestamp() + make_interval(secs => ?),
                    updated_at = statement_timestamp()
                WHERE id = ? AND user_id IS NOT NULL AND verified_at IS NULL AND invalidated_at IS NULL
                  AND consumed_at IS NULL AND expires_at > clock_timestamp()
                """, tokenHash, seconds, id) == 1;
    }

    public Optional<Challenge> verified(String tokenHash) {
        // The token has its own lifetime, independent of the original OTP deadline.
        return jdbc.query("""
                SELECT id, user_id, organization_id, phone_hash, credential_binding
                FROM password_reset_challenges WHERE reset_token_hash = ? AND verified_at IS NOT NULL
                  AND consumed_at IS NULL AND invalidated_at IS NULL AND reset_token_expires_at > clock_timestamp()
                """, (rs, i) -> new Challenge(rs.getObject("id", UUID.class), rs.getObject("user_id", UUID.class),
                rs.getObject("organization_id", UUID.class), rs.getString("phone_hash"),
                rs.getString("credential_binding")), tokenHash).stream().findFirst();
    }

    public boolean lockAccount(Challenge challenge) {
        // Keep the linked customer, tenant and role stable through the final eligibility check.
        return !jdbc.query("""
                SELECT u.id FROM users u
                JOIN customers c ON c.user_id = u.id AND c.organization_id = u.organization_id
                JOIN organizations o ON o.id = u.organization_id
                JOIN user_roles ur ON ur.user_id = u.id
                JOIN roles r ON r.id = ur.role_id
                WHERE u.id = ? AND u.organization_id = ?
                FOR UPDATE OF u FOR SHARE OF c, o, ur, r
                """,
                (rs, i) -> rs.getObject(1), challenge.userId(), challenge.organizationId()).isEmpty();
    }

    public boolean consume(Challenge challenge, String tokenHash) {
        return jdbc.update("""
                UPDATE password_reset_challenges SET consumed_at = clock_timestamp(), updated_at = clock_timestamp()
                WHERE id = ? AND reset_token_hash = ? AND verified_at IS NOT NULL AND consumed_at IS NULL
                  AND invalidated_at IS NULL AND reset_token_expires_at > clock_timestamp()
                """, challenge.id(), tokenHash) == 1;
    }

    public boolean changePassword(Challenge challenge, String encoded) {
        int changed = jdbc.update("""
                UPDATE users SET password_hash = ?, must_change_password = false, updated_at = clock_timestamp()
                WHERE id = ? AND organization_id = ? AND is_active AND NOT is_locked
                """, encoded, challenge.userId(), challenge.organizationId());
        jdbc.update("""
                UPDATE password_reset_challenges SET invalidated_at = clock_timestamp(), updated_at = clock_timestamp()
                WHERE user_id = ? AND organization_id = ? AND consumed_at IS NULL AND invalidated_at IS NULL
                """, challenge.userId(), challenge.organizationId());
        return changed == 1;
    }
}

package com.yantrago.api.repository;

import com.yantrago.api.config.PasswordResetProperties;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

@Repository
public class OtpIssuanceRepository {
    private final JdbcTemplate jdbc;
    private final int maxAttempts;

    public OtpIssuanceRepository(JdbcTemplate jdbc, PasswordResetProperties policy) {
        this.jdbc = jdbc;
        this.maxAttempts = policy.maxAttempts();
    }

    public record Challenge(UUID id, UUID userId, UUID organizationId, String phoneHash, String binding) {
        @Override
        public String toString() { return "Challenge[redacted]"; }
    }

    // Domain audit rows commit with their challenge state, not in the interceptor's independent transaction.
    @Transactional(propagation = Propagation.MANDATORY)
    public void audit(Challenge challenge, String action, String ip) {
        jdbc.update("""
                INSERT INTO audit_logs (organization_id, user_id, action, resource_type, ip_address, created_at)
                VALUES (?, ?, ?, 'AUTH', ?, clock_timestamp())
                """, challenge.organizationId(), challenge.userId(), action, ip);
    }

    public Optional<String> phoneHash(UUID id) {
        return jdbc.query("SELECT phone_hash FROM password_reset_challenges WHERE id = ?",
                (rs, i) -> rs.getString(1), id).stream().findFirst();
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public Instant lockPhone(String phoneHash) {
        // No row exists to lock on the first send. Use the same transaction lock across all replicas.
        jdbc.query("SELECT pg_advisory_xact_lock(hashtextextended(?, 0))", rs -> { }, phoneHash);
        return jdbc.queryForObject("SELECT clock_timestamp()", Timestamp.class).toInstant();
    }

    public Optional<Challenge> active(UUID id) {
        return jdbc.query("""
                SELECT id, user_id, organization_id, phone_hash, credential_binding
                FROM password_reset_challenges
                WHERE id = ? AND invalidated_at IS NULL AND consumed_at IS NULL
                  AND verified_at IS NULL AND failed_attempts < ? AND expires_at > clock_timestamp()
                """, (rs, i) -> new Challenge(id, rs.getObject("user_id", UUID.class),
                rs.getObject("organization_id", UUID.class), rs.getString("phone_hash"),
                rs.getString("credential_binding")), id, maxAttempts).stream().findFirst();
    }

    public List<Instant> recent(String phoneHash, Instant since) {
        return jdbc.query("""
                SELECT created_at FROM password_reset_challenges
                WHERE phone_hash = ? AND created_at > ? ORDER BY created_at DESC LIMIT 5
                """, (rs, i) -> rs.getTimestamp(1).toInstant(), phoneHash, Timestamp.from(since));
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void replace(Challenge challenge, String otpHash, int ttlSeconds, String ip) {
        jdbc.update("""
                UPDATE password_reset_challenges SET invalidated_at = clock_timestamp(), updated_at = clock_timestamp()
                WHERE phone_hash = ? AND invalidated_at IS NULL AND consumed_at IS NULL
                """, challenge.phoneHash());
        jdbc.update("""
                INSERT INTO password_reset_challenges
                (id, user_id, organization_id, phone_hash, credential_binding, otp_hash,
                 created_at, updated_at, expires_at, request_ip)
                VALUES (?, ?, ?, ?, ?, ?, statement_timestamp(), statement_timestamp(),
                        statement_timestamp() + make_interval(secs => ?), ?)
                """, challenge.id(), challenge.userId(), challenge.organizationId(), challenge.phoneHash(),
                challenge.binding(), otpHash, ttlSeconds, ip);
    }
}

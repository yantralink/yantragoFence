package com.yantrago.api.service;

import com.yantrago.api.model.PasswordResetChallenge;
import com.yantrago.api.repository.PasswordResetChallengeRepository;
import jakarta.persistence.EntityManager;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.context.jdbc.Sql;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.UUID;

import static org.assertj.core.api.Assertions.*;

// V1 and V2 create both referenced tables. Other features require PostGIS; recovery does not.
@DataJpaTest(properties = "spring.flyway.target=2")
@Sql("/db/migration/V66__password_reset_challenges.sql")
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
class PasswordResetChallengePostgresTest {
    @DynamicPropertySource
    static void disposableDatabase(DynamicPropertyRegistry registry) {
        String schema = "recovery" + UUID.randomUUID().toString().replace("-", "");
        registry.add("spring.datasource.url", () -> "jdbc:postgresql://127.0.0.1:"
                + System.getenv("BR05_TEST_PG_PORT") + "/postgres?currentSchema=" + schema);
        registry.add("spring.datasource.username", () -> "postgres");
        registry.add("spring.datasource.password", () -> "");
        registry.add("spring.flyway.schemas", () -> schema);
    }

    @Autowired private PasswordResetChallengeRepository repository;
    @Autowired private EntityManager entityManager;
    @Autowired private JdbcTemplate jdbc;

    @Test
    void retentionPreservesRecentRecords() {
        Instant expiry = Instant.now().minus(1, ChronoUnit.DAYS);
        var old = decoy("a", expiry);
        old.setCreatedAt(LocalDateTime.now().minusDays(31));
        repository.save(old);
        var recent = decoy("b", expiry);
        recent.setCreatedAt(LocalDateTime.now().minusDays(29));
        repository.saveAndFlush(recent);
        assertThat(repository.purgeExpiredBatch()).isOne();
        entityManager.clear();
        assertThat(repository.findById(old.getId())).isEmpty();
        assertThat(repository.findById(recent.getId())).isPresent();
    }

    @Test
    void rejectsChallengeForAnotherExistingOrganization() {
        var user = createUser(UUID.randomUUID());
        var otherOrg = UUID.randomUUID();
        jdbc.update("INSERT INTO organizations(id, name, slug) VALUES (?, 'other', 'other')", otherOrg);
        var invalid = new PasswordResetChallenge(UUID.randomUUID(), user, otherOrg, "a".repeat(64),
                "b".repeat(64), "c".repeat(64), Instant.now().plusSeconds(300), null);
        assertThatThrownBy(() -> repository.saveAndFlush(invalid))
                .isInstanceOf(DataIntegrityViolationException.class)
                .hasStackTraceContaining("fk_prc_user_organization");
    }

    private UUID createUser(UUID org) {
        var user = UUID.randomUUID();
        jdbc.update("INSERT INTO organizations(id, name, slug) VALUES (?, 'test', 'test')", org);
        jdbc.update("INSERT INTO users(id, organization_id, email, password_hash) VALUES (?, ?, 'test', 'unused')",
                user, org);
        return user;
    }

    @Test
    void persistsAccountBindingAndRejectsDuplicateTokenDigests() {
        var org = UUID.randomUUID();
        var user = createUser(org);
        for (int i = 0; i < 2; i++) {
            repository.saveAndFlush(new PasswordResetChallenge(UUID.randomUUID(), user, org, "a".repeat(64),
                    "b".repeat(64), "c".repeat(64), Instant.now().plusSeconds(300), null));
        }
        assertThatThrownBy(() -> jdbc.update("""
                UPDATE password_reset_challenges SET verified_at = now(), reset_token_hash = ?,
                    reset_token_expires_at = now() + interval '5 minutes' WHERE user_id = ?
                """, "d".repeat(64), user)).isInstanceOf(DuplicateKeyException.class);
    }

    @Test
    void decoysCountTowardsPhoneLimitsAcrossPersistenceContexts() {
        var expiry = Instant.now().truncatedTo(ChronoUnit.SECONDS).plusSeconds(300);
        var since = LocalDateTime.now().minusMinutes(1);
        var first = decoy("a", expiry);
        first.setCreatedAt(since.minusHours(2));
        repository.save(first);
        var latest = repository.save(decoy("a", expiry));
        repository.saveAndFlush(decoy("b", expiry));
        entityManager.clear();
        var stored = repository.findFirstByPhoneHashOrderByCreatedAtDesc("a".repeat(64)).orElseThrow();
        assertThat(stored.getId()).isEqualTo(latest.getId());
        assertThat(stored.getExpiresAt()).isEqualTo(expiry);
        assertThat(stored.getUserId()).isNull();
        assertThat(repository.countByPhoneHashAndCreatedAtGreaterThanEqual("a".repeat(64), since)).isOne();
    }

    @Test
    void databaseRejectsPartiallyBoundChallenge() {
        var invalid = new PasswordResetChallenge(UUID.randomUUID(), null, null, "a".repeat(64),
                "b".repeat(64), "c".repeat(64), Instant.now(), null);
        assertThatThrownBy(() -> repository.saveAndFlush(invalid)).isInstanceOf(DataIntegrityViolationException.class);
    }

    private PasswordResetChallenge decoy(String phone, Instant expiry) {
        return new PasswordResetChallenge(UUID.randomUUID(), null, null, phone.repeat(64),
                null, "c".repeat(64), expiry, null);
    }
}

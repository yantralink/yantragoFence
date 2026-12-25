package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.dto.auth.OtpChallengeResponse;
import com.yantrago.api.exception.PasswordResetException;
import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.RecoveryAccountRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.context.jdbc.Sql;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.List;
import java.util.UUID;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;

import static org.assertj.core.api.Assertions.*;
import static org.mockito.Mockito.*;

@DataJpaTest(properties = {"spring.flyway.target=3", "auth.password-reset.enabled=true",
        "auth.password-reset.completions-per-minute=50",
        "auth.password-reset.max-attempts=2",
        "auth.password-reset.hmac-secret=only-for-testing-this-disposable-database",
        "auth.password-reset.sends-per-minute=30", "auth.password-reset.daily-sms-budget=100"})
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
@Transactional(propagation = Propagation.NOT_SUPPORTED)
@EnableConfigurationProperties(PasswordResetProperties.class)
@Import({OtpIssuanceRepository.class, RecoveryAccountRepository.class, RecoveryCodes.class,
        PasswordResetService.class, OtpDispatch.class})
@Sql(scripts = {"/db/migration/V11__create_audit_logs.sql",
        "/db/migration/V18__add_customer_role.sql", "/db/migration/V19__add_customer_user_link.sql",
        "/db/migration/V66__password_reset_challenges.sql"}, executionPhase = Sql.ExecutionPhase.BEFORE_TEST_CLASS)
class OtpIssuancePostgresTest {
    private static final String IP = "127.0.0.1";
    private static final AtomicLong NUMBERS = new AtomicLong(9000000000L);
    private final String phone = Long.toString(NUMBERS.incrementAndGet());
    private final UUID org = UUID.randomUUID();
    private final UUID user = UUID.randomUUID();

    @DynamicPropertySource
    static void database(DynamicPropertyRegistry registry) {
        String schema = "otp" + UUID.randomUUID().toString().replace("-", "");
        registry.add("spring.datasource.url", () -> "jdbc:postgresql://127.0.0.1:"
                + System.getenv("BR05_TEST_PG_PORT") + "/postgres?currentSchema=" + schema);
        registry.add("spring.datasource.username", () -> "postgres");
        registry.add("spring.datasource.password", () -> "");
        registry.add("spring.flyway.schemas", () -> schema);
    }

    @Autowired PasswordResetService service;
    @Autowired JdbcTemplate db;
    @Autowired OtpIssuanceRepository challenges;
    @Autowired RecoveryCodes codes;
    @Autowired TransactionTemplate transactions;
    @MockBean RecoveryAdmission admission;
    @MockBean SmsService sms;

    @BeforeEach
    void setup() {
        when(sms.sendPasswordResetOtp(anyString(), anyString())).thenReturn(SmsService.Outcome.HTTP_SUCCESS);
    }

    private void customer(UUID owner, UUID id) {
        db.update("INSERT INTO organizations(id,name,slug) VALUES (?, 'test', ?)", owner, owner.toString());
        db.update("""
                INSERT INTO users(id,organization_id,email,phone,password_hash)
                VALUES (?, ?, ?, ?, 'test-hash')
                """, id, owner, "+91 " + phone, phone);
        db.update("INSERT INTO customers(organization_id,user_id,name,phone) VALUES (?, ?, 'test', ?)",
                owner, id, phone.substring(0, 5) + "-" + phone.substring(5));
        db.update("INSERT INTO user_roles(user_id,role_id) SELECT ?,id FROM roles WHERE name='customer'", id);
    }

    @Test
    void sendsOnlyAfterCommitAndStoresOnlyBoundDigests() {
        customer(org, user);
        var response = transactions.execute(tx -> {
            var challenge = service.send("+91" + phone, IP);
            verifyNoInteractions(sms);
            return challenge;
        });
        var otp = ArgumentCaptor.forClass(String.class);
        verify(sms, timeout(3000)).sendPasswordResetOtp(eq(phone), otp.capture());
        assertThat(otp.getValue()).matches("[0-9]{6}");
        var row = challenges.active(response.challengeId()).orElseThrow();
        assertThat(row.userId()).isEqualTo(user);
        assertThat(row.organizationId()).isEqualTo(org);
        assertThat(row.phoneHash()).isEqualTo(codes.phoneHash(phone));
        assertThat(db.queryForObject("SELECT otp_hash FROM password_reset_challenges WHERE id = ?",
                String.class, row.id())).isEqualTo(codes.otpHash(row.id(), otp.getValue()));
        assertThat(response.expiresIn()).isEqualTo(300);
        assertThat(response.resendAfter()).isEqualTo(60);
    }

    @ParameterizedTest
    @ValueSource(strings = {"unknown", "duplicate", "locked", "inactive", "inactiveOrg", "inactiveCustomer",
            "drift", "privileged", "badLogin", "malformed"})
    void ineligibleNumbersGetIndistinguishableDecoys(String state) {
        if (!state.equals("unknown")) customer(org, user);
        switch (state) {
            case "duplicate" -> customer(UUID.randomUUID(), UUID.randomUUID());
            case "locked" -> db.update("UPDATE users SET is_locked=true WHERE id=?", user);
            case "inactive" -> db.update("UPDATE users SET is_active=false WHERE id=?", user);
            case "inactiveOrg" -> db.update("UPDATE organizations SET is_active=false WHERE id=?", org);
            case "inactiveCustomer" -> db.update("UPDATE customers SET is_active=false WHERE user_id=?", user);
            case "drift" -> db.update("UPDATE customers SET phone='8000000000' WHERE user_id=?", user);
            case "privileged" -> db.update("""
                    WITH extra AS (INSERT INTO roles(name) VALUES (?) RETURNING id)
                    INSERT INTO user_roles(user_id,role_id) SELECT ?,id FROM extra
                    """, user.toString(), user);
            case "badLogin" -> db.update("UPDATE users SET email='other' WHERE id=?", user);
            case "malformed" -> db.update("UPDATE users SET phone='invalid' || phone WHERE id=?", user);
        }
        var response = service.send(phone, IP);
        assertThat(challenges.active(response.challengeId()).orElseThrow().userId()).isNull();
        assertThat(response.message()).isEqualTo("If this number is eligible, you should receive a code shortly.");
        verifyNoInteractions(sms);
    }

    @Test
    void resendRequiresCurrentUnexpiredIdAndUsesSharedCooldown() {
        customer(org, user);
        var first = service.send(phone, IP);
        assertError(() -> service.resend(first.challengeId(), IP), "OTP_RATE_LIMITED");
        assertError(() -> service.send("+91" + phone, IP), "OTP_RATE_LIMITED");
        age(first);
        var second = service.resend(first.challengeId(), IP);
        assertThat(second.challengeId()).isNotEqualTo(first.challengeId());
        assertThat(challenges.active(second.challengeId()).orElseThrow().userId()).isEqualTo(user);
        assertError(() -> service.resend(first.challengeId(), IP), "OTP_EXPIRED");
        db.update("UPDATE password_reset_challenges SET expires_at=now() WHERE id=?", second.challengeId());
        assertError(() -> service.resend(second.challengeId(), IP), "OTP_EXPIRED");
        assertError(() -> service.resend(UUID.randomUUID(), IP), "OTP_INVALID");
    }

    @Test
    void resendNeverPromotesDecoysOrRebindsChangedCredentials() {
        var unknown = service.send(phone, IP);
        customer(org, user);
        age(unknown);
        var decoy = service.resend(unknown.challengeId(), IP);
        assertThat(challenges.active(decoy.challengeId()).orElseThrow().userId()).isNull();
        age(decoy);
        var real = service.send(phone, IP);
        db.update("UPDATE users SET password_hash='changed' WHERE id=?", user);
        assertThat(codes.revalidate(challenges.active(real.challengeId()).orElseThrow())).isEmpty();
    }

    @Test
    void rejectedReservationLeavesPriorChallengeUsable() {
        var first = service.send(phone, IP);
        age(first);
        doThrow(PasswordResetException.limited(120)).when(admission).reserveSms();
        assertError(() -> service.resend(first.challengeId(), IP), "OTP_RATE_LIMITED");
        assertThat(challenges.active(first.challengeId())).isPresent();
    }

    @Test
    void changedRecipientCannotReceiveResentCode() {
        customer(org, user);
        var first = service.send(phone, IP);
        age(first);
        db.update("UPDATE users SET phone='8000000000',email='8000000000' WHERE id=?", user);
        db.update("UPDATE customers SET phone='8000000000' WHERE user_id=?", user);
        var replacement = service.resend(first.challengeId(), IP);
        assertThat(challenges.active(replacement.challengeId()).orElseThrow().userId()).isNull();
        assertThat(challenges.active(first.challengeId())).isEmpty();
    }

    @Test
    void hourlyAndDailyLimitsSurviveReplacement() {
        for (int i = 0; i < 3; i++) age(service.send(phone, IP));
        assertError(() -> service.send(phone, IP), "OTP_RATE_LIMITED");
        db.update("UPDATE password_reset_challenges SET created_at=now()-interval '2 hours' WHERE phone_hash=?",
                codes.phoneHash(phone));
        for (int i = 0; i < 2; i++) age(service.send(phone, IP));
        assertError(() -> service.send(phone, IP), "OTP_RATE_LIMITED");
    }

    @Test
    void rollbackDiscardsBothChallengeAndDispatch() {
        customer(org, user);
        transactions.executeWithoutResult(tx -> {
            service.send(phone, IP);
            tx.setRollbackOnly();
        });
        assertThat(db.queryForObject("SELECT count(*) FROM password_reset_challenges WHERE phone_hash=?",
                Integer.class, codes.phoneHash(phone))).isZero();
        verifyNoInteractions(sms);
    }

    @Test
    void configuredAttemptLimitStopsResendEvenBeforeRowCleanup() {
        var first = service.send(phone, IP);
        age(first);
        db.update("UPDATE password_reset_challenges SET failed_attempts=2 WHERE id=?", first.challengeId());
        assertError(() -> service.resend(first.challengeId(), IP), "OTP_EXPIRED");
        verify(admission, times(1)).reserveSms();
    }

    @Test
    void simultaneousFirstRequestsSerializeAcrossTransactions() throws Exception {
        race(() -> service.send(phone, IP), "OTP_RATE_LIMITED");
    }

    @Test
    void concurrentResendsReplaceExactlyOnce() throws Exception {
        var first = service.send(phone, IP);
        age(first);
        race(() -> service.resend(first.challengeId(), IP), "OTP_EXPIRED");
        verify(admission, times(2)).reserveSms();
        assertThat(challenges.active(first.challengeId())).isEmpty();
    }

    private void race(Runnable request, String rejected) throws Exception {
        var pool = Executors.newFixedThreadPool(2);
        var barrier = new CyclicBarrier(2);
        try {
            java.util.concurrent.Callable<String> send = () -> {
                barrier.await(5, TimeUnit.SECONDS);
                try {
                    request.run();
                    return "issued";
                } catch (PasswordResetException ex) {
                    return ex.body().get("code").toString();
                }
            };
            var results = pool.invokeAll(List.of(send, send), 10, TimeUnit.SECONDS);
            assertThat(List.of(results.get(0).get(), results.get(1).get()))
                    .containsExactlyInAnyOrder("issued", rejected);
        } finally {
            pool.shutdownNow();
        }
    }

    private void age(OtpChallengeResponse response) {
        db.update("UPDATE password_reset_challenges SET created_at=now()-interval '61 seconds' WHERE id=?",
                response.challengeId());
    }

    private void assertError(Runnable action, String code) {
        assertThatThrownBy(action::run).isInstanceOfSatisfying(PasswordResetException.class, ex -> {
            assertThat(ex.body()).containsEntry("code", code);
            if (code.equals("OTP_RATE_LIMITED")) assertThat(ex.retryAfter()).isPositive();
        });
    }
}

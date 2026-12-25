package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.dto.auth.LoginRequest;
import com.yantrago.api.dto.auth.LoginResponse;
import com.yantrago.api.dto.auth.RefreshTokenRequest;
import com.yantrago.api.dto.auth.ResetPasswordRequest;
import com.yantrago.api.dto.auth.VerifyOtpRequest;
import com.yantrago.api.exception.PasswordResetException;
import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.RecoveryAccountRepository;
import com.yantrago.api.repository.RecoveryCompletionRepository;
import com.yantrago.api.websocket.WebSocketSessionRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.boot.test.mock.mockito.SpyBean;
import org.springframework.context.annotation.Import;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.context.jdbc.Sql;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;

import static org.assertj.core.api.Assertions.*;
import static org.mockito.Mockito.*;

@DataJpaTest(properties = {"spring.flyway.target=3", "auth.password-reset.enabled=true",
        "auth.password-reset.hmac-secret=synthetic-only-for-recovery-tests-32",
        "auth.password-reset.sends-per-minute=30", "auth.password-reset.daily-sms-budget=100",
        "auth.password-reset.completions-per-minute=50",
        "jwt.access.secret=synthetic-access-for-integration-tests",
        "jwt.refresh.secret=synthetic-refresh-for-integration-tests"})
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
@EnabledIfEnvironmentVariable(named = "BR05_TEST_PG_PORT", matches = "[0-9]+")
@Transactional(propagation = Propagation.NOT_SUPPORTED)
@EnableConfigurationProperties(PasswordResetProperties.class)
@Import({OtpIssuanceRepository.class, RecoveryAccountRepository.class, RecoveryCompletionRepository.class,
        RecoveryCodes.class, PasswordResetService.class, RecoveryCompletionService.class, OtpDispatch.class,
        SessionRevocationService.class, JwtService.class, AuthService.class, BCryptPasswordEncoder.class})
@Sql(scripts = {"/db/migration/V11__create_audit_logs.sql", "/db/migration/V14__create_refresh_tokens.sql",
        "/db/migration/V18__add_customer_role.sql", "/db/migration/V19__add_customer_user_link.sql",
        "/db/migration/V39__user_preferred_locale.sql", "/db/migration/V63__users_must_change_password.sql",
        "/db/migration/V66__password_reset_challenges.sql"}, executionPhase = Sql.ExecutionPhase.BEFORE_TEST_CLASS)
class RecoveryCompletionPostgresTest {
    private static final String IP = "127.0.0.1";
    private static final String OLD = "test-previous";
    private static final String NEW = "test-replacement";
    private static final AtomicLong SEQUENCE = new AtomicLong(9111000000L);
    private final String phone = Long.toString(SEQUENCE.incrementAndGet());
    private final UUID org = UUID.randomUUID();
    private final UUID user = UUID.randomUUID();

    @Autowired JdbcTemplate db;
    @SpyBean BCryptPasswordEncoder passwords;
    @Autowired PasswordResetService issuance;
    @Autowired RecoveryCompletionService completion;
    @Autowired RecoveryCodes codes;
    @Autowired JwtService jwt;
    @Autowired AuthService auth;
    @Autowired TransactionTemplate transactions;
    @MockBean RecoveryAdmission admission;
    @MockBean SmsService sms;
    @MockBean WebSocketSessionRegistry sockets;

    @DynamicPropertySource
    static void database(DynamicPropertyRegistry registry) {
        String schema = "completion" + UUID.randomUUID().toString().replace("-", "");
        registry.add("spring.datasource.url", () -> "jdbc:postgresql://127.0.0.1:"
                + System.getenv("BR05_TEST_PG_PORT") + "/postgres?currentSchema=" + schema);
        registry.add("spring.datasource.username", () -> "postgres");
        registry.add("spring.datasource.password", () -> "");
        registry.add("spring.flyway.schemas", () -> schema);
    }

    @BeforeEach
    void setup() {
        when(sms.sendPasswordResetOtp(anyString(), anyString())).thenReturn(SmsService.Outcome.HTTP_SUCCESS);
        when(sms.sendPasswordChangedNotice(anyString())).thenReturn(SmsService.Outcome.HTTP_SUCCESS);
        db.update("INSERT INTO organizations(id,name,slug) VALUES (?, 'test', ?)", org, org.toString());
        db.update("""
                INSERT INTO users(id, organization_id, email, phone, password_hash, must_change_password)
                VALUES (?, ?, ?, ?, ?, true)
                """, user, org, "+91 " + phone, phone, passwords.encode(OLD));
        db.update("INSERT INTO customers(organization_id,user_id,name,phone) VALUES (?, ?, 'test', ?)", org, user, phone);
        db.update("INSERT INTO user_roles(user_id,role_id) SELECT ?,id FROM roles WHERE name='customer'", user);
    }

    private VerifyOtpRequest issue() {
        var id = issuance.send(phone, IP).challengeId();
        var otp = ArgumentCaptor.forClass(String.class);
        verify(sms, timeout(3000)).sendPasswordResetOtp(eq(phone), otp.capture());
        return new VerifyOtpRequest(id, otp.getValue());
    }

    private ResetPasswordRequest verified() {
        return new ResetPasswordRequest(completion.verify(issue(), IP).resetToken(), NEW);
    }

    private LoginResponse login(String password) {
        var request = new LoginRequest();
        request.setEmail("+91 " + phone);
        request.setPassword(password);
        return auth.login(request);
    }

    @Test
    void resetChangesLoginRevokesSessionsAndCommitsExactlyOneNotice() {
        login(OLD);
        var otp = issue();
        var token = completion.verify(otp, IP);
        assertThat(token.resetToken()).matches("[A-Za-z0-9_-]{43}");
        assertThat(jwt.validateAccessToken(token.resetToken())).isFalse();
        assertThat(db.queryForObject("SELECT reset_token_hash FROM password_reset_challenges WHERE id=?",
                String.class, otp.challengeId())).isEqualTo(jwt.hashToken(token.resetToken()));
        error(() -> completion.verify(otp, IP), "OTP_EXPIRED");
        var request = new ResetPasswordRequest(token.resetToken(), NEW);
        transactions.executeWithoutResult(tx -> {
            completion.reset(request, IP);
            verify(sms, never()).sendPasswordChangedNotice(anyString());
            verifyNoInteractions(sockets);
        });
        error(() -> completion.reset(request, IP), "RESET_TOKEN_INVALID");
        verify(sms, timeout(3000).times(1)).sendPasswordChangedNotice(phone);
        verify(sockets).closeSessionsForUser(user);
        assertThat(liveSessions()).isZero();
        assertThat(audits("PASSWORD_RESET_COMPLETED")).isOne();
        assertThat(audits("PASSWORD_RESET_REQUESTED")).isOne();
        assertThat(db.queryForObject("SELECT must_change_password FROM users WHERE id=?", Boolean.class, user)).isFalse();
        assertThatThrownBy(() -> login(OLD)).isInstanceOf(IllegalArgumentException.class);
        assertThat(login(NEW).getRefreshToken()).isNotBlank();
    }

    @Test
    void failuresCommitAndLockEvenWhenTheCorrectCodeIsSubsequentlyEntered() {
        var real = issue();
        var wrong = new VerifyOtpRequest(real.challengeId(), real.otp().equals("000000") ? "111111" : "000000");
        error(() -> completion.verify(wrong, IP), "OTP_INVALID");
        error(() -> completion.verify(wrong, IP), "OTP_INVALID");
        error(() -> completion.verify(wrong, IP), "OTP_LOCKED");
        error(() -> completion.verify(real, IP), "OTP_EXPIRED");
        assertThat(audits("PASSWORD_RESET_OTP_FAILED")).isEqualTo(3);
        verify(sms, never()).sendPasswordChangedNotice(anyString());
    }

    @Test
    void decoyCannotVerifyEvenWithMatchingDigest() {
        var id = issuance.send("9999999999", IP).challengeId();
        db.update("UPDATE password_reset_challenges SET otp_hash=? WHERE id=?", codes.otpHash(id, "004821"), id);
        error(() -> completion.verify(new VerifyOtpRequest(id, "004821"), IP), "OTP_INVALID");
        verifyNoInteractions(sms);
    }

    @Test
    void leadingZerosAndIndependentExpiryWindows() {
        var id = issue().challengeId();
        db.update("UPDATE password_reset_challenges SET otp_hash=? WHERE id=?", codes.otpHash(id, "004821"), id);
        var token = completion.verify(new VerifyOtpRequest(id, "004821"), IP);
        db.update("UPDATE password_reset_challenges SET expires_at=now() WHERE id=?", id);
        completion.reset(new ResetPasswordRequest(token.resetToken(), NEW), IP);
        verify(sms, timeout(3000)).sendPasswordChangedNotice(phone);
    }

    @Test
    void expiredCodeAndUnknownChallengeAreRejected() {
        var otp = issue();
        db.update("UPDATE password_reset_challenges SET expires_at=now() WHERE id=?", otp.challengeId());
        error(() -> completion.verify(otp, IP), "OTP_EXPIRED");
        error(() -> completion.verify(new VerifyOtpRequest(UUID.randomUUID(), otp.otp()), IP), "OTP_INVALID");
    }

    @Test
    void rejectedPasswordDoesNotConsumeTokenAndExpiredTokenCannotReset() {
        var valid = verified();
        for (String password : List.of(OLD, CustomerService.DEFAULT_CUSTOMER_PASSWORD)) {
            error(() -> completion.reset(new ResetPasswordRequest(valid.resetToken(), password), IP), "PASSWORD_NOT_ALLOWED");
        }
        db.update("UPDATE password_reset_challenges SET reset_token_expires_at=now() WHERE user_id=?", user);
        error(() -> completion.reset(valid, IP), "RESET_TOKEN_INVALID");
        verify(sms, never()).sendPasswordChangedNotice(anyString());
    }

    @Test
    void changedCustomerPhoneBlocksAnAlreadyVerifiedReset() {
        var valid = verified();
        db.update("UPDATE customers SET phone='8000000000' WHERE user_id=?", user);
        error(() -> completion.reset(valid, IP), "RESET_TOKEN_INVALID");
        verify(sms, never()).sendPasswordChangedNotice(anyString());
    }

    @Test
    void interveningPasswordChangeInvalidatesVerifiedToken() {
        var valid = verified();
        db.update("UPDATE users SET password_hash=? WHERE id=?", passwords.encode("admin-change"), user);
        error(() -> completion.reset(valid, IP), "RESET_TOKEN_INVALID");
        assertThat(login("admin-change").getAccessToken()).isNotBlank();
    }

    @Test
    void rollbackRestoresTokenPasswordAndSessionsWhileNoticeFailureDoesNotUndoReset() {
        login(OLD);
        var valid = verified();
        transactions.executeWithoutResult(tx -> {
            completion.reset(valid, IP);
            tx.setRollbackOnly();
        });
        assertThat(liveSessions()).isOne();
        assertThat(audits("PASSWORD_RESET_COMPLETED")).isZero();
        verifyNoInteractions(sockets);
        verify(sms, never()).sendPasswordChangedNotice(anyString());
        when(sms.sendPasswordChangedNotice(phone)).thenThrow(new IllegalStateException());
        completion.reset(valid, IP);
        verify(sms, timeout(3000)).sendPasswordChangedNotice(phone);
        assertThat(login(NEW).getAccessToken()).isNotBlank();
    }

    @Test
    void concurrentVerificationsAndResetsHaveOnlyOneWinner() throws Exception {
        var otp = issue();
        String token = RecoveryRace.oneWinner(() -> completion.verify(otp, IP).resetToken());
        assertThat(RecoveryRace.oneWinner(() -> {
            completion.reset(new ResetPasswordRequest(token, NEW), IP);
            return "completed";
        })).isEqualTo("completed");
        verify(sms, timeout(3000)).sendPasswordChangedNotice(phone);
        assertThat(audits("PASSWORD_RESET_COMPLETED")).isOne();
    }

    @Test
    void concurrentLoginAndRefreshDoNotLeaveOldSessionsAfterReset() throws Exception {
        var refresh = new RefreshTokenRequest();
        refresh.setRefreshToken(login(OLD).getRefreshToken());
        var valid = verified();
        var results = RecoveryRace.run(List.of(
                () -> { completion.reset(valid, IP); return null; },
                () -> catchThrowable(() -> login(OLD)),
                () -> catchThrowable(() -> auth.refresh(refresh))));
        if (results.get(1) != null) assertThat(results.get(1)).isInstanceOf(IllegalArgumentException.class);
        if (results.get(2) != null) assertThat(results.get(2)).isInstanceOf(IllegalStateException.class);
        assertThat(liveSessions()).isZero();
    }

    @Test
    void parallelIncorrectCodesCommitExactlyThreeFailures() throws Exception {
        var real = issue();
        var wrong = new VerifyOtpRequest(real.challengeId(), real.otp().equals("000000") ? "111111" : "000000");
        var results = RecoveryRace.run(4, () -> {
            var error = catchThrowableOfType(() -> completion.verify(wrong, IP), PasswordResetException.class);
            return error.body().get("code").toString();
        });
        assertThat(results).containsExactlyInAnyOrder("OTP_INVALID", "OTP_INVALID", "OTP_LOCKED", "OTP_EXPIRED");
        assertThat(audits("PASSWORD_RESET_OTP_FAILED")).isEqualTo(3);
    }

    @Test
    void customerChangeDuringEncodingStopsTheReset() {
        var valid = verified();
        doAnswer(call -> {
            db.update("UPDATE customers SET is_active=false WHERE user_id=?", user);
            return call.callRealMethod();
        }).when(passwords).encode(NEW);
        error(() -> completion.reset(valid, IP), "RESET_TOKEN_INVALID");
        assertThat(audits("PASSWORD_RESET_COMPLETED")).isZero();
        verify(sms, never()).sendPasswordChangedNotice(anyString());
    }

    private int liveSessions() {
        return db.queryForObject("SELECT count(*) FROM refresh_tokens WHERE user_id=? AND revoked_at IS NULL",
                Integer.class, user);
    }

    private int audits(String action) {
        return db.queryForObject("SELECT count(*) FROM audit_logs WHERE organization_id=? AND user_id=? AND action=?",
                Integer.class, org, user, action);
    }

    private void error(Runnable action, String code) {
        assertThatThrownBy(action::run).isInstanceOfSatisfying(PasswordResetException.class,
                ex -> assertThat(ex.body()).containsEntry("code", code));
    }
}

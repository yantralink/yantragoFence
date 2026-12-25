package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.dto.auth.ResetPasswordRequest;
import com.yantrago.api.dto.auth.ResetTokenResponse;
import com.yantrago.api.dto.auth.VerifyOtpRequest;
import com.yantrago.api.exception.PasswordResetException;
import com.yantrago.api.exception.PasswordResetException.Code;
import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.OtpIssuanceRepository.Challenge;
import com.yantrago.api.repository.RecoveryAccountRepository.Account;
import com.yantrago.api.repository.RecoveryCompletionRepository;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.Optional;

import static com.yantrago.api.exception.PasswordResetException.Code.*;

@Service
public class RecoveryCompletionService {
    private final RecoveryAdmission admission;
    private final OtpIssuanceRepository challenges;
    private final RecoveryCompletionRepository completion;
    private final RecoveryCodes codes;
    private final PasswordResetProperties policy;
    private final PasswordEncoder passwords;
    private final JwtService jwt;
    private final SessionRevocationService sessions;
    private final OtpDispatch dispatch;
    private final TransactionTemplate transactions;

    public RecoveryCompletionService(RecoveryAdmission admission, OtpIssuanceRepository challenges,
                                     RecoveryCompletionRepository completion, RecoveryCodes codes,
                                     PasswordResetProperties policy, PasswordEncoder passwords, JwtService jwt,
                                     SessionRevocationService sessions, OtpDispatch dispatch, TransactionTemplate transactions) {
        this.admission = admission;
        this.challenges = challenges;
        this.completion = completion;
        this.codes = codes;
        this.policy = policy;
        this.passwords = passwords;
        this.jwt = jwt;
        this.sessions = sessions;
        this.dispatch = dispatch;
        this.transactions = transactions;
    }

    public ResetTokenResponse verify(VerifyOtpRequest request, String ip) {
        admission.admitCompletion(ip);
        var result = transactions.execute(status -> verifyLocked(request, ip));
        // Wrong guesses must commit their counters before Spring maps them to an HTTP error.
        if (result.error() != null) throw new PasswordResetException(result.error());
        return result.response();
    }

    private Verification verifyLocked(VerifyOtpRequest request, String ip) {
        var id = request.challengeId();
        challenges.lockPhone(challenges.phoneHash(id).orElseThrow(() -> new PasswordResetException(OTP_INVALID)));
        var challenge = challenges.active(id).orElseThrow(() -> new PasswordResetException(OTP_EXPIRED));
        String expected = completion.otpHash(id).orElseThrow(() -> new PasswordResetException(OTP_EXPIRED));
        if (!codes.matchesOtp(id, request.otp(), expected) || lockedAccount(challenge).isEmpty()) {
            int attempts = completion.recordFailure(id, policy.maxAttempts());
            if (attempts == 0) throw new PasswordResetException(OTP_EXPIRED);
            challenges.audit(challenge, "PASSWORD_RESET_OTP_FAILED", ip);
            return new Verification(null, attempts >= policy.maxAttempts() ? OTP_LOCKED : OTP_INVALID);
        }
        String token = codes.resetToken();
        if (!completion.verify(id, jwt.hashToken(token), policy.resetTokenTtlSeconds())) {
            throw new PasswordResetException(OTP_EXPIRED);
        }
        challenges.audit(challenge, "PASSWORD_RESET_OTP_VERIFIED", ip);
        return new Verification(new ResetTokenResponse(token, policy.resetTokenTtlSeconds()), null);
    }

    public void reset(ResetPasswordRequest request, String ip) {
        admission.admitCompletion(ip);
        String digest = jwt.hashToken(request.resetToken());
        transactions.executeWithoutResult(status -> resetLocked(digest, request.newPassword(), ip));
    }

    private void resetLocked(String digest, String password, String ip) {
        var initial = completion.verified(digest).orElseThrow(() -> new PasswordResetException(RESET_TOKEN_INVALID));
        challenges.lockPhone(initial.phoneHash());
        var challenge = completion.verified(digest).orElseThrow(() -> new PasswordResetException(RESET_TOKEN_INVALID));
        var account = codes.revalidate(challenge).orElseThrow(() -> new PasswordResetException(RESET_TOKEN_INVALID));
        if (CustomerService.DEFAULT_CUSTOMER_PASSWORD.equals(password) || passwords.matches(password, account.passwordHash())) {
            throw new PasswordResetException(PASSWORD_NOT_ALLOWED);
        }
        String encoded = passwords.encode(password);
        // BCrypt is deliberately slow. Recheck under row locks after it, not just before it.
        if (lockedAccount(challenge).isEmpty() || !completion.consume(challenge, digest)
                || !completion.changePassword(challenge, encoded)) {
            throw new PasswordResetException(RESET_TOKEN_INVALID);
        }
        sessions.revokeForPasswordReset(account.userId());
        challenges.audit(challenge, "PASSWORD_RESET_COMPLETED", ip);
        dispatch.noticeAfterCommit(challenge);
    }

    private Optional<Account> lockedAccount(Challenge challenge) {
        if (challenge.userId() == null || !completion.lockAccount(challenge)) return Optional.empty();
        return codes.revalidate(challenge);
    }

    private record Verification(ResetTokenResponse response, Code error) {}
}

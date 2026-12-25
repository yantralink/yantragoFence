package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.dto.auth.OtpChallengeResponse;
import com.yantrago.api.exception.PasswordResetException;
import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.RecoveryAccountRepository;
import com.yantrago.api.repository.RecoveryAccountRepository.Account;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import java.util.function.Supplier;

import static com.yantrago.api.exception.PasswordResetException.Code.*;

@Service
public class PasswordResetService {
    private static final String MESSAGE = "If this number is eligible, you should receive a code shortly.";
    private final PasswordResetProperties policy;
    private final RecoveryAdmission admission;
    private final RecoveryAccountRepository accounts;
    private final OtpIssuanceRepository challenges;
    private final RecoveryCodes codes;
    private final OtpDispatch dispatch;
    private final TransactionTemplate transactions;

    public PasswordResetService(PasswordResetProperties policy, RecoveryAdmission admission,
                                RecoveryAccountRepository accounts, OtpIssuanceRepository challenges,
                                RecoveryCodes codes, OtpDispatch dispatch, TransactionTemplate transactions) {
        this.policy = policy;
        this.admission = admission;
        this.accounts = accounts;
        this.challenges = challenges;
        this.codes = codes;
        this.dispatch = dispatch;
        this.transactions = transactions;
    }

    public OtpChallengeResponse send(String mobile, String ip) {
        admission.admit(ip);
        String phone = mobile.startsWith("+91") ? mobile.substring(3) : mobile;
        String hash = codes.phoneHash(phone);
        return transactions.execute(status -> issue(hash, ip, challenges.lockPhone(hash), () -> accounts.resolve(phone)));
    }

    public OtpChallengeResponse resend(UUID id, String ip) {
        admission.admit(ip);
        return transactions.execute(status -> {
            String hash = challenges.phoneHash(id).orElseThrow(() -> new PasswordResetException(OTP_INVALID));
            Instant now = challenges.lockPhone(hash);
            var previous = challenges.active(id).orElseThrow(() -> new PasswordResetException(OTP_EXPIRED));
            return issue(hash, ip, now, () -> codes.revalidate(previous));
        });
    }

    private OtpChallengeResponse issue(String hash, String ip, Instant now, Supplier<Optional<Account>> recipient) {
        checkLimits(hash, now);
        admission.reserveSms();
        UUID id = UUID.randomUUID();
        String otp = codes.generate();
        var challenge = codes.bind(id, hash, recipient.get());
        challenges.replace(challenge, codes.otpHash(id, otp), policy.otpTtlSeconds(), ip);
        challenges.audit(challenge, "PASSWORD_RESET_REQUESTED", ip);
        if (challenge.userId() != null) dispatch.afterCommit(id, otp);
        return new OtpChallengeResponse(id, policy.otpTtlSeconds(), policy.resendCooldownSeconds(), MESSAGE);
    }

    private void checkLimits(String hash, Instant now) {
        var recent = challenges.recent(hash, now.minusSeconds(86400));
        long wait = Math.max(remaining(recent, 1, policy.resendCooldownSeconds(), now),
                Math.max(remaining(recent, policy.hourlyLimit(), 3600, now),
                        remaining(recent, policy.dailyLimit(), 86400, now)));
        if (wait > 0) throw PasswordResetException.limited(wait);
    }

    private long remaining(List<Instant> recent, int limit, int window, Instant now) {
        if (recent.size() < limit) return 0;
        return window - Duration.between(recent.get(limit - 1), now).getSeconds();
    }
}

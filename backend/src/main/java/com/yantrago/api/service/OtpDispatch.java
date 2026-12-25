package com.yantrago.api.service;

import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.OtpIssuanceRepository.Challenge;
import jakarta.annotation.PreDestroy;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.util.UUID;

@Component
public class OtpDispatch {
    private static final Logger log = LoggerFactory.getLogger(OtpDispatch.class);
    private final ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
    private final OtpIssuanceRepository challenges;
    private final RecoveryCodes codes;
    private final SmsService sms;

    public OtpDispatch(OtpIssuanceRepository challenges, RecoveryCodes codes, SmsService sms) {
        this.challenges = challenges;
        this.codes = codes;
        this.sms = sms;
        executor.setThreadNamePrefix("recovery-sms-");
        executor.setCorePoolSize(2);
        executor.setMaxPoolSize(4);
        executor.setQueueCapacity(32);
        executor.initialize();
    }

    public void afterCommit(UUID id, String otp) {
        enqueueAfterCommit(() -> deliver(id, otp));
    }

    public void noticeAfterCommit(Challenge challenge) {
        enqueueAfterCommit(() -> deliverNotice(challenge));
    }

    void deliverNotice(Challenge challenge) {
        // The credential binding has changed by design. Only the original recipient is valid.
        var recipient = codes.verifiedRecipient(challenge);
        if (recipient.isEmpty()) {
            log.warn("Password change notice skipped: recipient no longer eligible");
            return;
        }
        var outcome = sms.sendPasswordChangedNotice(recipient.get().phone());
        if (outcome != SmsService.Outcome.HTTP_SUCCESS) log.warn("Password change notice outcome={}", outcome);
    }

    private void enqueueAfterCommit(Runnable task) {
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                try {
                    executor.execute(() -> safelyRun(task));
                } catch (RuntimeException ex) {
                    log.warn("Recovery dispatch not queued: {}", ex.getClass().getSimpleName());
                }
            }
        });
    }

    private void safelyRun(Runnable task) {
        try {
            task.run();
        } catch (RuntimeException ex) {
            log.warn("Recovery notification failed: {}", ex.getClass().getSimpleName());
        }
    }

    void deliver(UUID id, String otp) {
        try {
            var challenge = challenges.active(id).filter(c -> c.userId() != null);
            if (challenge.isEmpty()) return;
            var account = codes.revalidate(challenge.get());
            // A queued OTP can expire or be replaced while the recipient is being rechecked.
            if (account.isEmpty() || !challenge.equals(challenges.active(id))) return;
            SmsService.Outcome outcome = sms.sendPasswordResetOtp(account.get().phone(), otp);
            if (outcome != SmsService.Outcome.HTTP_SUCCESS) log.warn("Recovery dispatch outcome={}", outcome);
        } catch (RuntimeException ex) {
            log.warn("Recovery dispatch failed: {}", ex.getClass().getSimpleName());
        }
    }

    @PreDestroy
    public void close() { executor.shutdown(); }
}

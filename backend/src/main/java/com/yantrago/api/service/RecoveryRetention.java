package com.yantrago.api.service;

import com.yantrago.api.repository.PasswordResetChallengeRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

@Component
public class RecoveryRetention {
    private static final Logger log = LoggerFactory.getLogger(RecoveryRetention.class);
    private final PasswordResetChallengeRepository challenges;

    public RecoveryRetention(PasswordResetChallengeRepository challenges) {
        this.challenges = challenges;
    }

    @Scheduled(initialDelayString = "PT5M", fixedDelayString = "PT5M")
    public void purge() {
        int removed = challenges.purgeExpiredBatch();
        if (removed > 0) log.info("Removed {} password recovery records past retention", removed);
    }
}

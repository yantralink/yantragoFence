package com.yantrago.api.service;

import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;

/**
 * Deletes rejected registration requests seven days after review. Pending and
 * approved requests are intentionally untouched.
 */
@Component
public class MachineRegistrationCleanupScheduler {

    private static final Logger log = LoggerFactory.getLogger(MachineRegistrationCleanupScheduler.class);
    private static final long REJECTED_RETENTION_DAYS = 7;

    private final MachineRegistrationRequestRepository registrationRequestRepository;
    private final TimeProvider timeProvider;

    public MachineRegistrationCleanupScheduler(MachineRegistrationRequestRepository registrationRequestRepository,
                                               TimeProvider timeProvider) {
        this.registrationRequestRepository = registrationRequestRepository;
        this.timeProvider = timeProvider;
    }

    @Scheduled(cron = "${machine-registration.cleanup-cron:0 0 2 * * *}")
    @Transactional
    public void cleanupRejectedRequests() {
        LocalDateTime cutoff = timeProvider.now().minusDays(REJECTED_RETENTION_DAYS);
        int deleted = registrationRequestRepository.deleteByStatusAndReviewedAtBefore(
                MachineRegistrationStatus.REJECTED, cutoff);
        if (deleted > 0) {
            log.info("Deleted {} rejected machine registration requests older than {}", deleted, cutoff);
        }
    }
}

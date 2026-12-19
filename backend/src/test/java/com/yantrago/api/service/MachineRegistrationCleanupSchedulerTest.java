package com.yantrago.api.service;

import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import org.junit.jupiter.api.Test;

import java.time.LocalDateTime;

import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class MachineRegistrationCleanupSchedulerTest {

    @Test
    void cleanupRejectedRequests_deletesRejectedRequestsReviewedMoreThanSevenDaysAgo() {
        MachineRegistrationRequestRepository repository = mock(MachineRegistrationRequestRepository.class);
        TimeProvider timeProvider = mock(TimeProvider.class);
        LocalDateTime now = LocalDateTime.of(2026, 12, 16, 2, 0);
        when(timeProvider.now()).thenReturn(now);
        when(repository.deleteByStatusAndReviewedAtBefore(
                MachineRegistrationStatus.REJECTED, now.minusDays(7))).thenReturn(3);

        new MachineRegistrationCleanupScheduler(repository, timeProvider).cleanupRejectedRequests();

        verify(repository).deleteByStatusAndReviewedAtBefore(
                MachineRegistrationStatus.REJECTED, now.minusDays(7));
    }
}

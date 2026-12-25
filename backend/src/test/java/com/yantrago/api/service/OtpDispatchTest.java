package com.yantrago.api.service;

import com.yantrago.api.repository.OtpIssuanceRepository;
import com.yantrago.api.repository.OtpIssuanceRepository.Challenge;
import com.yantrago.api.repository.RecoveryAccountRepository.Account;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.mockito.Mockito.*;

class OtpDispatchTest {
    private final OtpIssuanceRepository challenges = mock(OtpIssuanceRepository.class);
    private final RecoveryCodes codes = mock(RecoveryCodes.class);
    private final SmsService sms = mock(SmsService.class);
    private final OtpDispatch dispatch = new OtpDispatch(challenges, codes, sms);
    private final Challenge challenge = new Challenge(UUID.randomUUID(), UUID.randomUUID(), UUID.randomUUID(),
            "phone-digest", "credential-binding");
    private final Account account = new Account(challenge.userId(), challenge.organizationId(), "9000000000", "hash");

    @AfterEach
    void close() {
        dispatch.close();
    }

    @Test
    void replacementDuringRecipientLookupCancelsQueuedDelivery() {
        when(challenges.active(challenge.id())).thenReturn(Optional.of(challenge)).thenReturn(Optional.empty());
        when(codes.revalidate(challenge)).thenReturn(Optional.of(account));
        dispatch.deliver(challenge.id(), "042135");
        verify(codes).revalidate(challenge);
        verifyNoInteractions(sms);
    }

    @Test
    void changedAccountIsSkipped() {
        when(challenges.active(challenge.id())).thenReturn(Optional.of(challenge));
        when(codes.revalidate(challenge)).thenReturn(Optional.empty());
        dispatch.deliver(challenge.id(), "042135");
        verifyNoInteractions(sms);
    }

    @Test
    void changedOrErasedRecipientDoesNotReceiveQueuedNotice() {
        when(codes.verifiedRecipient(challenge)).thenReturn(Optional.empty());
        dispatch.deliverNotice(challenge);
        verifyNoInteractions(sms);
    }

    @Test
    void providerExceptionDoesNotTriggerRetry() {
        when(challenges.active(challenge.id())).thenReturn(Optional.of(challenge));
        when(codes.revalidate(challenge)).thenReturn(Optional.of(account));
        when(sms.sendPasswordResetOtp(anyString(), anyString())).thenThrow(new IllegalStateException());
        assertThatCode(() -> dispatch.deliver(challenge.id(), "042135")).doesNotThrowAnyException();
        verify(sms).sendPasswordResetOtp(account.phone(), "042135");
        verifyNoMoreInteractions(sms);
    }
}

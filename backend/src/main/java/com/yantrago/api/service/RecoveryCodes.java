package com.yantrago.api.service;

import com.yantrago.api.config.PasswordResetProperties;
import com.yantrago.api.repository.OtpIssuanceRepository.Challenge;
import com.yantrago.api.repository.RecoveryAccountRepository;
import com.yantrago.api.repository.RecoveryAccountRepository.Account;
import org.springframework.stereotype.Component;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Locale;
import java.util.Optional;
import java.util.UUID;

@Component
public class RecoveryCodes {
    private final SecureRandom random = new SecureRandom();
    private final PasswordResetProperties policy;
    private final RecoveryAccountRepository accounts;

    public RecoveryCodes(PasswordResetProperties policy, RecoveryAccountRepository accounts) {
        this.policy = policy;
        this.accounts = accounts;
    }

    String generate() {
        return String.format(Locale.ROOT, "%06d", random.nextInt(1_000_000));
    }

    String phoneHash(String phone) { return digest("phone:" + phone); }
    String otpHash(UUID id, String otp) { return digest("otp:" + id + ":" + otp); }

    boolean matchesOtp(UUID id, String otp, String expected) {
        return equal(otpHash(id, otp), expected);
    }

    String resetToken() {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    Challenge bind(UUID id, String hash, Optional<Account> recipient) {
        return recipient.map(a -> new Challenge(id, a.userId(), a.organizationId(), hash,
                digest("credential:" + id + ":" + a.passwordHash())))
                .orElseGet(() -> new Challenge(id, null, null, hash, null));
    }

    Optional<Account> verifiedRecipient(Challenge challenge) {
        return accounts.resolveBound(challenge.userId(), challenge.organizationId())
                .filter(a -> equal(challenge.phoneHash(), phoneHash(a.phone())));
    }

    Optional<Account> revalidate(Challenge challenge) {
        return verifiedRecipient(challenge)
                .filter(a -> equal(challenge.binding(), digest("credential:" + challenge.id() + ":" + a.passwordHash())));
    }

    private boolean equal(String first, String second) {
        return MessageDigest.isEqual(first.getBytes(StandardCharsets.US_ASCII), second.getBytes(StandardCharsets.US_ASCII));
    }

    private String digest(String input) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(policy.hmacSecret().getBytes(StandardCharsets.UTF_8), mac.getAlgorithm()));
            return HexFormat.of().formatHex(mac.doFinal(input.getBytes(StandardCharsets.UTF_8)));
        } catch (GeneralSecurityException ex) {
            throw new IllegalStateException("Recovery digest unavailable", ex);
        }
    }
}

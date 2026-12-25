package com.yantrago.api.model;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;

import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "password_reset_challenges")
public class PasswordResetChallenge extends BaseEntity {
    @Column(name = "user_id", updatable = false)
    private UUID userId;
    @Column(name = "organization_id", updatable = false)
    private UUID organizationId;
    @Column(name = "phone_hash", nullable = false, length = 64, updatable = false)
    private String phoneHash;
    @Column(name = "credential_binding", length = 64, updatable = false)
    private String credentialBinding;
    @Column(name = "otp_hash", nullable = false, length = 64, updatable = false)
    private String otpHash;
    @Column(name = "expires_at", nullable = false, updatable = false)
    private Instant expiresAt;
    @Column(name = "failed_attempts", nullable = false)
    private int failedAttempts;
    @Column(name = "verified_at")
    private Instant verifiedAt;
    @Column(name = "reset_token_hash", length = 64)
    private String resetTokenHash;
    @Column(name = "reset_token_expires_at")
    private Instant resetTokenExpiresAt;
    @Column(name = "consumed_at")
    private Instant consumedAt;
    @Column(name = "invalidated_at")
    private Instant invalidatedAt;
    @Column(name = "request_ip", length = 45, updatable = false)
    private String requestIp;

    protected PasswordResetChallenge() {}

    public PasswordResetChallenge(UUID id, UUID userId, UUID organizationId, String phoneHash,
                                  String credentialBinding, String otpHash, Instant expiresAt, String requestIp) {
        this.id = id;
        this.userId = userId;
        this.organizationId = organizationId;
        this.phoneHash = phoneHash;
        this.credentialBinding = credentialBinding;
        this.otpHash = otpHash;
        this.expiresAt = expiresAt;
        this.requestIp = requestIp;
    }

    public UUID getUserId() { return userId; }
    public UUID getOrganizationId() { return organizationId; }
    public String getPhoneHash() { return phoneHash; }
    public String getCredentialBinding() { return credentialBinding; }
    public String getOtpHash() { return otpHash; }
    public Instant getExpiresAt() { return expiresAt; }
    public int getFailedAttempts() { return failedAttempts; }
    public Instant getVerifiedAt() { return verifiedAt; }
    public Instant getResetTokenExpiresAt() { return resetTokenExpiresAt; }
    public Instant getConsumedAt() { return consumedAt; }
    public Instant getInvalidatedAt() { return invalidatedAt; }
}

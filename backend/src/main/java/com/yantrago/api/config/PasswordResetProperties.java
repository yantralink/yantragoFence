package com.yantrago.api.config;

import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties("auth.password-reset")
public record PasswordResetProperties(
        boolean enabled, String hmacSecret,
        @Min(300) @Max(300) int otpTtlSeconds,
        @Min(1) @Max(300) int resetTokenTtlSeconds,
        @Min(1) @Max(3) int maxAttempts,
        @Min(60) @Max(299) int resendCooldownSeconds,
        @Min(1) @Max(3) int hourlyLimit,
        @Min(1) @Max(5) int dailyLimit,
        @Min(0) int sendsPerMinute, @Min(0) int dailySmsBudget, boolean perIpEnabled,
        @Min(0) int completionsPerMinute) {

    @AssertTrue(message = "Set send, completion and SMS limits before enabling recovery")
    public boolean isBudgetConfigured() {
        return !enabled || (sendsPerMinute > 0 && dailySmsBudget > 0 && completionsPerMinute > 0);
    }

    @AssertTrue(message = "Enabled password recovery requires a dedicated HMAC secret of at least 32 characters")
    public boolean isSecretConfigured() {
        return !enabled || (hmacSecret != null && hmacSecret.strip().length() >= 32);
    }

    @Override
    public String toString() {
        return "PasswordResetProperties[enabled=" + enabled + "]";
    }
}

package com.yantrago.api.config;

import jakarta.validation.Valid;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties("sms")
public record SmsProperties(@NotNull Provider provider, @Valid @NotNull ThreeBits threebits) {
    public enum Provider { NONE, THREEBITS }

    public record ThreeBits(String username, String password, @Min(1) @Max(15) int timeoutSeconds) {
        @Override
        public String toString() {
            return "ThreeBits[timeoutSeconds=" + timeoutSeconds + "]";
        }
    }

    @AssertTrue(message = "3Bits requires SMS_USERNAME and SMS_PASSWORD")
    public boolean isConfigured() {
        return provider != Provider.THREEBITS || (threebits != null
                && threebits.username() != null && !threebits.username().isBlank()
                && threebits.password() != null && !threebits.password().isBlank());
    }
}

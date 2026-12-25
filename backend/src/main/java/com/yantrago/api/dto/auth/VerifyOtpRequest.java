package com.yantrago.api.dto.auth;

import com.fasterxml.jackson.databind.annotation.JsonDeserialize;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;

import java.util.UUID;

public record VerifyOtpRequest(
        @NotNull UUID challengeId,
        @JsonDeserialize(using = RecoveryStringDeserializer.class) @NotNull @Pattern(regexp = "[0-9]{6}") String otp) {
    @Override
    public String toString() { return "VerifyOtpRequest[redacted]"; }
}

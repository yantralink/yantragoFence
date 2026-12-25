package com.yantrago.api.dto.auth;

import com.fasterxml.jackson.databind.annotation.JsonDeserialize;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.nio.charset.StandardCharsets;

public record ResetPasswordRequest(
        @JsonDeserialize(using = RecoveryStringDeserializer.class)
        @NotBlank @Pattern(regexp = "[A-Za-z0-9_-]{43}") String resetToken,
        @JsonDeserialize(using = RecoveryStringDeserializer.class)
        @NotBlank @Size(max = 72) String newPassword) {

    @AssertTrue
    public boolean isPasswordLengthValid() {
        return newPassword != null && newPassword.length() <= 72
                && newPassword.codePointCount(0, newPassword.length()) >= 8
                && StandardCharsets.UTF_8.newEncoder().canEncode(newPassword)
                && newPassword.getBytes(StandardCharsets.UTF_8).length <= 72;
    }

    @Override
    public String toString() { return "ResetPasswordRequest[redacted]"; }
}

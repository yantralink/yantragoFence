package com.yantrago.api.dto.auth;

public record ResetTokenResponse(String resetToken, int expiresIn) {
    @Override
    public String toString() { return "ResetTokenResponse[redacted]"; }
}

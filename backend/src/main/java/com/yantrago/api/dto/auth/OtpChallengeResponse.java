package com.yantrago.api.dto.auth;

import java.util.UUID;

public record OtpChallengeResponse(UUID challengeId, int expiresIn, int resendAfter, String message) {}

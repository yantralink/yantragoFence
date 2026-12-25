package com.yantrago.api.dto.auth;

import jakarta.validation.constraints.NotNull;

import java.util.UUID;

public record ResendOtpRequest(@NotNull UUID challengeId) {}

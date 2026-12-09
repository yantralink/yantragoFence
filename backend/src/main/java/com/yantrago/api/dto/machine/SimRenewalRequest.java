package com.yantrago.api.dto.machine;

import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDate;

public record SimRenewalRequest(
        @NotNull @DecimalMin(value = "0.01") BigDecimal amount,
        @Pattern(regexp = "^[A-Za-z]{3}$") String currency,
        @Size(max = 50) String provider,
        @Size(max = 100) String planName,
        @NotNull LocalDate validUntil
) {
}

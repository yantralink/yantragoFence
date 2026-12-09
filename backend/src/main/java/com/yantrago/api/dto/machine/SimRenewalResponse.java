package com.yantrago.api.dto.machine;

import java.time.LocalDate;
import java.util.UUID;

public record SimRenewalResponse(
        UUID rechargeId,
        UUID machineId,
        LocalDate previousSimExpiryDate,
        LocalDate simExpiryDate
) {
}

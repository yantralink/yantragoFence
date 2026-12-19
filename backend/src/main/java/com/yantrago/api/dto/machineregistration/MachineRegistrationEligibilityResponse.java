package com.yantrago.api.dto.machineregistration;

public record MachineRegistrationEligibilityResponse(
        String machineId,
        MachineRegistrationEligibilityStatus status
) {
}

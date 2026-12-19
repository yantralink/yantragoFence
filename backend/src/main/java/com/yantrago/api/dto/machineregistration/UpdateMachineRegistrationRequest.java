package com.yantrago.api.dto.machineregistration;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record UpdateMachineRegistrationRequest(
        @NotBlank @Size(max = 255) String customerName,
        @NotBlank @Size(max = 50) String mobileNumber
) {
}

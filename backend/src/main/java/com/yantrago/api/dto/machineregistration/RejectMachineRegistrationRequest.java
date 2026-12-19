package com.yantrago.api.dto.machineregistration;

import jakarta.validation.constraints.Size;

public record RejectMachineRegistrationRequest(
        @Size(max = 500) String reason
) {
}

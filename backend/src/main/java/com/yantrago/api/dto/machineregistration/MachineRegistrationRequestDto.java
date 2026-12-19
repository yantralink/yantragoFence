package com.yantrago.api.dto.machineregistration;

import com.yantrago.api.model.MachineRegistrationStatus;

import java.time.LocalDateTime;
import java.util.UUID;

public record MachineRegistrationRequestDto(
        UUID id,
        String machineId,
        String machineName,
        String imei,
        String customerName,
        String mobileNumber,
        String organizationName,
        MachineRegistrationStatus status,
        UUID customerId,
        int matchedCustomerCount,
        UUID matchedCustomerId,
        String matchedCustomerName,
        String rejectionReason,
        LocalDateTime createdAt,
        LocalDateTime updatedAt,
        LocalDateTime reviewedAt
) {
}

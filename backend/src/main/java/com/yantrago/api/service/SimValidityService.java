package com.yantrago.api.service;

import com.yantrago.api.dto.machine.SimRenewalRequest;
import com.yantrago.api.dto.machine.SimRenewalResponse;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineAssignment;
import com.yantrago.api.model.Recharge;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.RechargeRepository;
import com.yantrago.api.security.TenantGuard;
import jakarta.persistence.EntityManager;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.UUID;

@Service
public class SimValidityService {

    private static final Logger log = LoggerFactory.getLogger(SimValidityService.class);
    private static final ZoneId CUSTOMER_ZONE = ZoneId.of("Asia/Kolkata");

    private final DeviceRepository deviceRepository;
    private final MachineAssignmentRepository machineAssignmentRepository;
    private final RechargeRepository rechargeRepository;
    private final TenantGuard tenantGuard;
    private final EntityManager entityManager;

    public SimValidityService(DeviceRepository deviceRepository,
                              MachineAssignmentRepository machineAssignmentRepository,
                              RechargeRepository rechargeRepository,
                              TenantGuard tenantGuard,
                              EntityManager entityManager) {
        this.deviceRepository = deviceRepository;
        this.machineAssignmentRepository = machineAssignmentRepository;
        this.rechargeRepository = rechargeRepository;
        this.tenantGuard = tenantGuard;
        this.entityManager = entityManager;
    }

    /**
     * Initializes the complimentary first-year validity exactly once. The date belongs
     * to the SIM/device, so reassignment must never reset it.
     */
    @Transactional
    public void initializeForFirstAssignment(Machine machine, MachineAssignment assignment) {
        deviceRepository.findByMachineId(machine.getId()).ifPresent(device -> {
            if (device.getSimExpiryDate() != null) {
                return;
            }
            LocalDateTime firstAssignedAt = machineAssignmentRepository
                    .findFirstByMachineIdOrderByAssignedAtAsc(machine.getId())
                    .map(MachineAssignment::getAssignedAt)
                    .orElse(assignment.getAssignedAt());
            LocalDate expiryDate = toCustomerDate(firstAssignedAt).plusYears(1);
            int updated = deviceRepository.initializeSimExpiryDate(device.getId(), expiryDate);
            if (updated > 0) {
                entityManager.refresh(device);
                log.info("Initialized SIM expiry machineId={} deviceId={} expiryDate={}",
                        machine.getId(), device.getId(), expiryDate);
            }
        });
    }

    /**
     * Advances current validity from recharge history without ever reducing it.
     */
    @Transactional
    public void refreshFromRecharges(UUID deviceId) {
        rechargeRepository.findMaxValidUntilByDeviceId(deviceId)
                .map(SimValidityService::toCustomerDate)
                .ifPresent(expiryDate -> deviceRepository.advanceSimExpiryDate(deviceId, expiryDate));
    }

    /**
     * Records a real recharge and atomically advances the device validity. The device
     * row is locked for the duration of the transaction to serialize concurrent renewals.
     */
    @Transactional
    public SimRenewalResponse recordRenewal(Machine machine, SimRenewalRequest request) {
        validateRenewal(machine, request);
        tenantGuard.validateTenantAccess(machine.getOrganizationId());

        Device device = deviceRepository.findByMachineIdForUpdate(machine.getId())
                .orElseThrow(() -> new IllegalArgumentException("Machine has no device/SIM configured"));

        LocalDate today = LocalDate.now(CUSTOMER_ZONE);
        if (!request.validUntil().isAfter(today)) {
            throw new IllegalArgumentException("validUntil must be a future date");
        }

        LocalDate previousExpiryDate = effectiveExpiryBeforeRenewal(device);
        if (previousExpiryDate != null && !request.validUntil().isAfter(previousExpiryDate)) {
            throw new IllegalArgumentException("validUntil must be after the current SIM expiry date");
        }

        Recharge recharge = new Recharge();
        recharge.setOrganizationId(machine.getOrganizationId());
        recharge.setDeviceId(device.getId());
        recharge.setAmount(request.amount());
        recharge.setCurrency(normalizeCurrency(request.currency()));
        recharge.setProvider(trimToNull(request.provider()));
        recharge.setPlanName(trimToNull(request.planName()));
        recharge.setValidUntil(endOfCustomerDateInServerTime(request.validUntil()));
        recharge.setRechargedAt(LocalDateTime.now());
        recharge = rechargeRepository.save(recharge);

        refreshFromRecharges(device.getId());
        entityManager.refresh(device);
        LocalDate effectiveExpiryDate = device.getSimExpiryDate();

        log.info("Recorded SIM renewal machineId={} deviceId={} rechargeId={} customerId={} previousExpiry={} newExpiry={}",
                machine.getId(), device.getId(), recharge.getId(), machine.getCustomerId(), previousExpiryDate, effectiveExpiryDate);

        return new SimRenewalResponse(
                recharge.getId(),
                machine.getId(),
                previousExpiryDate,
                effectiveExpiryDate);
    }

    private LocalDate effectiveExpiryBeforeRenewal(Device device) {
        LocalDate deviceExpiryDate = device.getSimExpiryDate();
        LocalDate rechargeExpiryDate = rechargeRepository.findMaxValidUntilByDeviceId(device.getId())
                .map(SimValidityService::toCustomerDate)
                .orElse(null);
        if (deviceExpiryDate == null) {
            return rechargeExpiryDate;
        }
        if (rechargeExpiryDate == null || deviceExpiryDate.isAfter(rechargeExpiryDate)) {
            return deviceExpiryDate;
        }
        return rechargeExpiryDate;
    }

    private void validateRenewal(Machine machine, SimRenewalRequest request) {
        if (machine.getOrganizationId() == null) {
            throw new IllegalArgumentException("Machine must belong to an organization before SIM renewal");
        }
        if (request.amount() == null || request.amount().compareTo(new BigDecimal("0.01")) < 0) {
            throw new IllegalArgumentException("amount must be greater than zero");
        }
        if (request.validUntil() == null) {
            throw new IllegalArgumentException("validUntil is required");
        }
    }

    private static String normalizeCurrency(String currency) {
        String trimmed = trimToNull(currency);
        return trimmed == null ? "INR" : trimmed.toUpperCase();
    }

    private static String trimToNull(String value) {
        if (value == null) {
            return null;
        }
        String trimmed = value.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    private static LocalDate toCustomerDate(LocalDateTime serverLocalDateTime) {
        return serverLocalDateTime.atZone(ZoneId.systemDefault())
                .withZoneSameInstant(CUSTOMER_ZONE)
                .toLocalDate();
    }

    private static LocalDateTime endOfCustomerDateInServerTime(LocalDate customerDate) {
        return LocalDateTime.ofInstant(
                customerDate.atTime(23, 59, 59).atZone(CUSTOMER_ZONE).toInstant(),
                ZoneId.systemDefault());
    }
}

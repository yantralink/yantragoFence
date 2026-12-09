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
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class SimValidityServiceTest {

    private static final ZoneId CUSTOMER_ZONE = ZoneId.of("Asia/Kolkata");

    private DeviceRepository deviceRepository;
    private MachineAssignmentRepository machineAssignmentRepository;
    private RechargeRepository rechargeRepository;
    private TenantGuard tenantGuard;
    private EntityManager entityManager;
    private SimValidityService simValidityService;

    private final UUID machineId = UUID.randomUUID();
    private final UUID deviceId = UUID.randomUUID();
    private final UUID organizationId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        deviceRepository = mock(DeviceRepository.class);
        machineAssignmentRepository = mock(MachineAssignmentRepository.class);
        rechargeRepository = mock(RechargeRepository.class);
        tenantGuard = mock(TenantGuard.class);
        entityManager = mock(EntityManager.class);
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId)).thenReturn(Optional.empty());
        simValidityService = new SimValidityService(
                deviceRepository, machineAssignmentRepository, rechargeRepository, tenantGuard, entityManager);
    }

    @Test
    void initializeForFirstAssignment_setsDateOneYearAfterFirstAssignment() {
        Machine machine = machine();
        Device device = device(null);
        MachineAssignment assignment = assignment(LocalDateTime.of(2026, 12, 8, 12, 0));
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.of(device));
        when(machineAssignmentRepository.findFirstByMachineIdOrderByAssignedAtAsc(machineId))
                .thenReturn(Optional.of(assignment));

        LocalDate expectedExpiry = customerDate(assignment.getAssignedAt()).plusYears(1);
        when(deviceRepository.initializeSimExpiryDate(deviceId, expectedExpiry)).thenReturn(1);

        simValidityService.initializeForFirstAssignment(machine, assignment);

        verify(deviceRepository).initializeSimExpiryDate(deviceId, expectedExpiry);
        verify(entityManager).refresh(device);
    }

    @Test
    void initializeForFirstAssignment_doesNotResetExistingDeviceValidity() {
        Machine machine = machine();
        LocalDate existingExpiry = LocalDate.of(2028, 5, 20);
        Device device = device(existingExpiry);
        MachineAssignment assignment = assignment(LocalDateTime.of(2027, 1, 10, 12, 0));
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.of(device));

        simValidityService.initializeForFirstAssignment(machine, assignment);

        verify(deviceRepository, never()).initializeSimExpiryDate(any(UUID.class), any(LocalDate.class));
        assertEquals(existingExpiry, device.getSimExpiryDate());
    }

    @Test
    void recordRenewal_createsRechargeAndAdvancesExpiry() {
        Machine machine = machine();
        LocalDate previousExpiry = LocalDate.now(CUSTOMER_ZONE).plusMonths(2);
        Device device = device(previousExpiry);
        when(deviceRepository.findByMachineIdForUpdate(machineId)).thenReturn(Optional.of(device));
        when(rechargeRepository.save(any(Recharge.class))).thenAnswer(invocation -> {
            Recharge recharge = invocation.getArgument(0);
            recharge.setId(UUID.randomUUID());
            return recharge;
        });
        LocalDate newExpiry = previousExpiry.plusYears(1);
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId))
                .thenReturn(Optional.empty())
                .thenReturn(Optional.of(endOfCustomerDateInServerTime(newExpiry)));
        doAnswer(invocation -> {
            device.setSimExpiryDate(newExpiry);
            return null;
        }).when(entityManager).refresh(device);
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("1200.00"), "inr", " airtel ", " Annual Plan ", newExpiry);

        SimRenewalResponse response = simValidityService.recordRenewal(machine, request);

        ArgumentCaptor<Recharge> captor = ArgumentCaptor.forClass(Recharge.class);
        verify(rechargeRepository).save(captor.capture());
        Recharge recharge = captor.getValue();
        assertEquals(organizationId, recharge.getOrganizationId());
        assertEquals(deviceId, recharge.getDeviceId());
        assertEquals(new BigDecimal("1200.00"), recharge.getAmount());
        assertEquals("INR", recharge.getCurrency());
        assertEquals("airtel", recharge.getProvider());
        assertEquals("Annual Plan", recharge.getPlanName());
        assertEquals(endOfCustomerDateInServerTime(newExpiry), recharge.getValidUntil());
        assertNotNull(recharge.getRechargedAt());

        verify(deviceRepository).advanceSimExpiryDate(deviceId, newExpiry);
        verify(tenantGuard).validateTenantAccess(organizationId);
        assertEquals(machineId, response.machineId());
        assertEquals(previousExpiry, response.previousSimExpiryDate());
        assertEquals(newExpiry, response.simExpiryDate());
        verify(entityManager).refresh(device);
    }

    @Test
    void recordRenewal_rejectsDateThatDoesNotAdvanceExistingValidity() {
        Machine machine = machine();
        LocalDate previousExpiry = LocalDate.now(CUSTOMER_ZONE).plusMonths(2);
        Device device = device(previousExpiry);
        when(deviceRepository.findByMachineIdForUpdate(machineId)).thenReturn(Optional.of(device));
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("1200.00"), "INR", null, null, previousExpiry);

        assertThrows(IllegalArgumentException.class, () -> simValidityService.recordRenewal(machine, request));

        verify(rechargeRepository, never()).save(any(Recharge.class));
        verify(deviceRepository, never()).advanceSimExpiryDate(any(UUID.class), any(LocalDate.class));
    }

    @Test
    void recordRenewal_rejectsPastOrCurrentDate() {
        Machine machine = machine();
        Device device = device(null);
        when(deviceRepository.findByMachineIdForUpdate(machineId)).thenReturn(Optional.of(device));
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("1200.00"), "INR", null, null, LocalDate.now(CUSTOMER_ZONE));

        assertThrows(IllegalArgumentException.class, () -> simValidityService.recordRenewal(machine, request));

        verify(rechargeRepository, never()).save(any(Recharge.class));
    }

    @Test
    void recordRenewal_enforcesTenantBeforeWriting() {
        Machine machine = machine();
        doThrow(new SecurityException("cross-tenant access denied"))
                .when(tenantGuard).validateTenantAccess(organizationId);
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("1200.00"), "INR", null, null, LocalDate.now(CUSTOMER_ZONE).plusYears(1));

        assertThrows(SecurityException.class, () -> simValidityService.recordRenewal(machine, request));

        verify(rechargeRepository, never()).save(any(Recharge.class));
        verify(deviceRepository, never()).advanceSimExpiryDate(any(UUID.class), any(LocalDate.class));
    }

    @Test
    void initializeForFirstAssignment_leapDayProducesFebruary28InNonLeapYear() {
        Machine machine = machine();
        Device device = device(null);
        LocalDateTime assignedAt = LocalDateTime.ofInstant(
                LocalDate.of(2024, 2, 29).atTime(12, 0).atZone(CUSTOMER_ZONE).toInstant(),
                ZoneId.systemDefault());
        MachineAssignment assignment = assignment(assignedAt);
        when(deviceRepository.findByMachineId(machineId)).thenReturn(Optional.of(device));
        when(machineAssignmentRepository.findFirstByMachineIdOrderByAssignedAtAsc(machineId))
                .thenReturn(Optional.of(assignment));
        LocalDate expectedExpiry = customerDate(assignment.getAssignedAt()).plusYears(1);
        when(deviceRepository.initializeSimExpiryDate(deviceId, expectedExpiry)).thenReturn(1);

        simValidityService.initializeForFirstAssignment(machine, assignment);

        assertEquals(LocalDate.of(2025, 2, 28), expectedExpiry);
        verify(deviceRepository).initializeSimExpiryDate(deviceId, expectedExpiry);
    }

    @Test
    void refreshFromRecharges_advancesUsingMaximumValidUntilDate() {
        LocalDate expiryDate = LocalDate.now(CUSTOMER_ZONE).plusYears(1);
        LocalDateTime validUntil = endOfCustomerDateInServerTime(expiryDate);
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId)).thenReturn(Optional.of(validUntil));

        simValidityService.refreshFromRecharges(deviceId);

        verify(rechargeRepository).findMaxValidUntilByDeviceId(deviceId);
        verify(deviceRepository).advanceSimExpiryDate(deviceId, expiryDate);
    }

    @Test
    void refreshFromRecharges_doesNothingWhenNoNonNullValidUntilExists() {
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId)).thenReturn(Optional.empty());

        simValidityService.refreshFromRecharges(deviceId);

        verify(deviceRepository, never()).advanceSimExpiryDate(any(UUID.class), any(LocalDate.class));
    }

    @Test
    void recordRenewal_rejectsDateBehindExistingLaterRechargeValidity() {
        Machine machine = machine();
        LocalDate deviceExpiry = LocalDate.now(CUSTOMER_ZONE).plusMonths(1);
        Device device = device(deviceExpiry);
        when(deviceRepository.findByMachineIdForUpdate(machineId)).thenReturn(Optional.of(device));
        LocalDate requestedExpiry = deviceExpiry.plusMonths(3);
        LocalDate existingLaterExpiry = requestedExpiry.plusMonths(6);
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId))
                .thenReturn(Optional.of(endOfCustomerDateInServerTime(existingLaterExpiry)));
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("900.00"), "INR", null, null, requestedExpiry);

        assertThrows(IllegalArgumentException.class, () -> simValidityService.recordRenewal(machine, request));

        verify(rechargeRepository, never()).save(any(Recharge.class));
        verify(deviceRepository, never()).advanceSimExpiryDate(any(UUID.class), any(LocalDate.class));
    }

    @Test
    void recordRenewal_allowsAnyFutureDateAfterExpiredValidity() {
        Machine machine = machine();
        Device device = device(LocalDate.now(CUSTOMER_ZONE).minusDays(5));
        when(deviceRepository.findByMachineIdForUpdate(machineId)).thenReturn(Optional.of(device));
        when(rechargeRepository.save(any(Recharge.class))).thenAnswer(invocation -> {
            Recharge recharge = invocation.getArgument(0);
            recharge.setId(UUID.randomUUID());
            return recharge;
        });
        LocalDate newExpiry = LocalDate.now(CUSTOMER_ZONE).plusMonths(6);
        when(rechargeRepository.findMaxValidUntilByDeviceId(deviceId))
                .thenReturn(Optional.empty())
                .thenReturn(Optional.of(endOfCustomerDateInServerTime(newExpiry)));
        doAnswer(invocation -> {
            device.setSimExpiryDate(newExpiry);
            return null;
        }).when(entityManager).refresh(device);
        SimRenewalRequest request = new SimRenewalRequest(
                new BigDecimal("900.00"), "INR", null, null, newExpiry);

        SimRenewalResponse response = simValidityService.recordRenewal(machine, request);

        assertEquals(newExpiry, response.simExpiryDate());
        verify(rechargeRepository).save(any(Recharge.class));
        verify(deviceRepository).advanceSimExpiryDate(deviceId, newExpiry);
    }

    private Machine machine() {
        Machine machine = new Machine();
        machine.setId(machineId);
        machine.setOrganizationId(organizationId);
        machine.setMachineId("YG000001");
        machine.setName("Tractor-01");
        return machine;
    }

    private Device device(LocalDate expiryDate) {
        Device device = new Device();
        device.setId(deviceId);
        device.setMachineId(machineId);
        device.setOrganizationId(organizationId);
        device.setSimExpiryDate(expiryDate);
        return device;
    }

    private MachineAssignment assignment(LocalDateTime assignedAt) {
        MachineAssignment assignment = new MachineAssignment();
        assignment.setMachineId(machineId);
        assignment.setOrganizationId(organizationId);
        assignment.setCustomerId(UUID.randomUUID());
        assignment.setAssignedAt(assignedAt);
        return assignment;
    }

    private static LocalDate customerDate(LocalDateTime serverLocalDateTime) {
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

package com.yantrago.api.repository;

import com.yantrago.api.model.Device;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.Collection;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface DeviceRepository extends JpaRepository<Device, UUID> {

    Page<Device> findByOrganizationId(UUID organizationId, Pageable pageable);

    Optional<Device> findByImei(String imei);

    Optional<Device> findByOrganizationIdAndImei(UUID organizationId, String imei);

    Optional<Device> findByMachineId(UUID machineId);

    List<Device> findByMachineIdIn(Collection<UUID> machineIds);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("SELECT d FROM Device d WHERE d.machineId = :machineId")
    Optional<Device> findByMachineIdForUpdate(@Param("machineId") UUID machineId);

    /**
     * Updates only last_seen_at — a full-entity save() would write back
     * stale battery_pct/voltage/gsm columns and revert concurrent
     * telemetry updates (lost update).
     */
    @Modifying
    @Query("UPDATE Device d SET d.lastSeenAt = :seenAt WHERE d.id = :deviceId")
    int updateLastSeenAt(@Param("deviceId") UUID deviceId, @Param("seenAt") LocalDateTime seenAt);

    @Query("SELECT d.machineId FROM Device d WHERE d.id = :deviceId")
    Optional<UUID> findMachineIdById(@Param("deviceId") UUID deviceId);

    @Modifying(flushAutomatically = true)
    @Query("UPDATE Device d SET d.simExpiryDate = :expiryDate WHERE d.id = :deviceId AND d.simExpiryDate IS NULL")
    int initializeSimExpiryDate(@Param("deviceId") UUID deviceId, @Param("expiryDate") LocalDate expiryDate);

    @Modifying(flushAutomatically = true)
    @Query("UPDATE Device d SET d.simExpiryDate = :expiryDate WHERE d.id = :deviceId AND (d.simExpiryDate IS NULL OR d.simExpiryDate < :expiryDate)")
    int advanceSimExpiryDate(@Param("deviceId") UUID deviceId, @Param("expiryDate") LocalDate expiryDate);
}

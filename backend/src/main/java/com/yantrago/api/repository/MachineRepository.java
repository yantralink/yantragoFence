package com.yantrago.api.repository;

import com.yantrago.api.model.Machine;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.Optional;
import java.util.UUID;

public interface MachineRepository extends JpaRepository<Machine, UUID> {

    Page<Machine> findByOrganizationId(UUID organizationId, Pageable pageable);

    Page<Machine> findByOrganizationIdAndCustomerId(UUID organizationId, UUID customerId, Pageable pageable);

    Optional<Machine> findByOrganizationIdAndSerialNumber(UUID organizationId, String serialNumber);

    Optional<Machine> findByMachineId(String machineId);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("SELECT m FROM Machine m WHERE m.id = :id")
    Optional<Machine> findByIdForUpdate(@Param("id") UUID id);

    @Query("SELECT m FROM Machine m WHERE m.organizationId IS NULL")
    Page<Machine> findUnassigned(Pageable pageable);

    @Query("SELECT MAX(m.machineId) FROM Machine m")
    String findMaxMachineId();

    /**
     * Returns the highest machine_id matching the YG###### numeric format.
     * Excludes non-numeric IDs (e.g. "YG-SIM-01") that would break parsing.
     */
    @Query(value = "SELECT MAX(machine_id) FROM machines WHERE machine_id ~ '^YG[0-9]+$'", nativeQuery = true)
    String findMaxNumericMachineId();

    /**
     * Updates only is_online + last_seen_at — a full-entity save() would
     * write back stale columns loaded before a concurrent update.
     */
    @Modifying
    @Query("UPDATE Machine m SET m.isOnline = :online, m.lastSeenAt = :seenAt WHERE m.id = :machineId")
    int updateOnlineStatus(@Param("machineId") UUID machineId,
                           @Param("online") boolean online,
                           @Param("seenAt") java.time.LocalDateTime seenAt);
}

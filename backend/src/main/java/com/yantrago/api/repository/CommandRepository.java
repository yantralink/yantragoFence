package com.yantrago.api.repository;

import com.yantrago.api.model.MachineCommand;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface CommandRepository extends JpaRepository<MachineCommand, UUID> {

    /**
     * Loads a command under a pessimistic write lock. The result consumer and
     * the timeout scheduler can touch the same command at the same moment;
     * the lock plus a status re-check inside the transaction decides which
     * one wins — exactly one applies its change (Phase 1).
     */
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("SELECT c FROM MachineCommand c WHERE c.id = :id")
    Optional<MachineCommand> findByIdForUpdate(@Param("id") UUID id);

    /**
     * Open commands in a creation-time window, oldest first — the timeout
     * scheduler's sweep query. The upper bound excludes commands older than
     * 24 hours so a long outage cannot trigger a storm of stale notifications.
     */
    List<MachineCommand> findByStatusInAndCreatedAtBetweenOrderByCreatedAtAsc(
            List<String> statuses, LocalDateTime from, LocalDateTime to, Pageable pageable);

    /**
     * True while the machine has any open command — the fast-path check for
     * the one-open-command rule (Phase 2). The partial unique index
     * uq_machine_commands_one_open is the real guarantee; this exists so the
     * common case fails with a clear error instead of a constraint violation.
     */
    boolean existsByMachineIdAndStatusIn(UUID machineId, List<String> statuses);

    Page<MachineCommand> findByOrganizationId(UUID organizationId, Pageable pageable);

    Page<MachineCommand> findByOrganizationIdAndMachineId(UUID organizationId, UUID machineId, Pageable pageable);

    /** Command markers for the Analytics activity timeline. */
    List<MachineCommand> findByOrganizationIdAndMachineIdAndCreatedAtBetweenOrderByCreatedAtAsc(
            UUID organizationId, UUID machineId, LocalDateTime from, LocalDateTime to);

    /** DONE commands in range — the confirmed fence-state transitions. */
    List<MachineCommand> findByOrganizationIdAndMachineIdAndStatusAndCreatedAtBetweenOrderByCreatedAtAsc(
            UUID organizationId, UUID machineId, String status, LocalDateTime from, LocalDateTime to);

    /** Most recent DONE command before `from` — fence state entering the range. */
    Optional<MachineCommand> findTop1ByOrganizationIdAndMachineIdAndStatusAndCreatedAtLessThanOrderByCreatedAtDesc(
            UUID organizationId, UUID machineId, String status, LocalDateTime from);
}

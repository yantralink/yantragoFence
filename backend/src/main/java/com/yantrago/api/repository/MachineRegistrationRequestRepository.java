package com.yantrago.api.repository;

import com.yantrago.api.model.MachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

public interface MachineRegistrationRequestRepository extends JpaRepository<MachineRegistrationRequest, UUID> {

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("SELECT r FROM MachineRegistrationRequest r WHERE r.id = :id")
    Optional<MachineRegistrationRequest> findByIdForUpdate(@Param("id") UUID id);

    boolean existsByMachineIdAndStatus(UUID machineId, MachineRegistrationStatus status);

    long countByMobileNumberAndStatus(String mobileNumber, MachineRegistrationStatus status);

    Page<MachineRegistrationRequest> findByOrganizationIdAndStatus(
            UUID organizationId, MachineRegistrationStatus status, Pageable pageable);

    Page<MachineRegistrationRequest> findByOrganizationId(UUID organizationId, Pageable pageable);

    Page<MachineRegistrationRequest> findByStatus(MachineRegistrationStatus status, Pageable pageable);

    long countByOrganizationIdAndStatus(UUID organizationId, MachineRegistrationStatus status);

    long countByStatus(MachineRegistrationStatus status);

    @Modifying
    @Query("""
            DELETE FROM MachineRegistrationRequest r
            WHERE r.customerId = :customerId
               OR (r.organizationId = :organizationId AND r.mobileNumber = :mobileNumber)
            """)
    int deleteForCustomerErasure(@Param("customerId") UUID customerId,
                                 @Param("organizationId") UUID organizationId,
                                 @Param("mobileNumber") String mobileNumber);

    @Modifying
    @Query("DELETE FROM MachineRegistrationRequest r WHERE r.status = :status AND r.reviewedAt < :cutoff")
    int deleteByStatusAndReviewedAtBefore(@Param("status") MachineRegistrationStatus status,
                                          @Param("cutoff") LocalDateTime cutoff);

    /**
     * Inserts a pending request without throwing on the partial unique index.
     * A zero return means a concurrent submission already created a pending
     * request for this machine.
     */
    @Modifying
    @Query(value = """
            INSERT INTO machine_registration_requests (
                id, organization_id, machine_id, customer_name, mobile_number,
                status, created_at, updated_at
            ) VALUES (
                :id, :organizationId, :machineId, :customerName, :mobileNumber,
                :status, :createdAt, :updatedAt
            )
            ON CONFLICT (machine_id) WHERE status = 'PENDING' DO NOTHING
            """, nativeQuery = true)
    int insertPendingIfAbsent(@Param("id") UUID id,
                              @Param("organizationId") UUID organizationId,
                              @Param("machineId") UUID machineId,
                              @Param("customerName") String customerName,
                              @Param("mobileNumber") String mobileNumber,
                              @Param("status") String status,
                              @Param("createdAt") LocalDateTime createdAt,
                              @Param("updatedAt") LocalDateTime updatedAt);
}

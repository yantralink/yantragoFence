package com.yantrago.api.repository;

import com.yantrago.api.model.Recharge;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

public interface RechargeRepository extends JpaRepository<Recharge, UUID> {

    Page<Recharge> findByOrganizationId(UUID organizationId, Pageable pageable);

    Page<Recharge> findByOrganizationIdAndDeviceId(UUID organizationId, UUID deviceId, Pageable pageable);

    @Query("SELECT MAX(r.validUntil) FROM Recharge r WHERE r.deviceId = :deviceId")
    Optional<LocalDateTime> findMaxValidUntilByDeviceId(@Param("deviceId") UUID deviceId);
}

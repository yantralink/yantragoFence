package com.yantrago.api.repository;

import com.yantrago.api.model.Customer;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.Collection;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface CustomerRepository extends JpaRepository<Customer, UUID> {

    Page<Customer> findByOrganizationId(UUID organizationId, Pageable pageable);

    Optional<Customer> findByOrganizationIdAndPhone(UUID organizationId, String phone);

    Optional<Customer> findByUserId(UUID userId);

    @Query(value = """
            SELECT * FROM customers
            WHERE organization_id = :organizationId
              AND right(regexp_replace(phone, '[^0-9]', '', 'g'), 10) = :mobileNumber
            """, nativeQuery = true)
    List<Customer> findByOrganizationIdAndNormalizedPhone(@Param("organizationId") UUID organizationId,
                                                          @Param("mobileNumber") String mobileNumber);

    @Query(value = """
            SELECT * FROM customers
            WHERE organization_id IN (:organizationIds)
              AND right(regexp_replace(phone, '[^0-9]', '', 'g'), 10) IN (:mobileNumbers)
            """, nativeQuery = true)
    List<Customer> findByOrganizationIdsAndNormalizedPhones(
            @Param("organizationIds") Collection<UUID> organizationIds,
            @Param("mobileNumbers") Collection<String> mobileNumbers);
}

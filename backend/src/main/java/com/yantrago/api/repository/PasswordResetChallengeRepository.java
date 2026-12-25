package com.yantrago.api.repository;

import com.yantrago.api.model.PasswordResetChallenge;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

public interface PasswordResetChallengeRepository extends JpaRepository<PasswordResetChallenge, UUID> {
    @Transactional
    @Modifying
    @Query(value = """
            DELETE FROM password_reset_challenges WHERE id IN (
                SELECT id FROM password_reset_challenges
                WHERE created_at < CURRENT_TIMESTAMP - INTERVAL '30 days'
                ORDER BY created_at LIMIT 1000 FOR UPDATE SKIP LOCKED
            )
            """, nativeQuery = true)
    int purgeExpiredBatch();

    Optional<PasswordResetChallenge> findFirstByPhoneHashOrderByCreatedAtDesc(String phoneHash);

    long countByPhoneHashAndCreatedAtGreaterThanEqual(String phoneHash, LocalDateTime since);
}

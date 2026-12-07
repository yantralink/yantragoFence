package com.yantrago.api.service;

import com.yantrago.api.model.AuditLog;
import com.yantrago.api.repository.AuditLogRepository;
import com.yantrago.api.security.PermissionEvaluator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * Regression test for P16 — the audit-log composite-key bug.
 *
 * audit_logs is partitioned by created_at, so its primary key is the
 * composite (id, created_at). Hibernate forbids mutating key fields during
 * persist: assigning them in @PrePersist crashed the flush with "identifier
 * of an instance of AuditLog was altered" and the audit row was silently
 * lost — 78 times in one production day, dropping COMMAND_ISSUE, LOGIN and
 * token-refresh entries (Phase 0 finding).
 *
 * The fix: both key parts are assigned in persistAuditLog BEFORE save().
 * These tests pin that contract — the entity handed to the repository must
 * already carry its full composite key.
 */
class AuditLogServiceTest {

    private AuditLogRepository auditLogRepository;
    private AuditLogService auditLogService;

    @BeforeEach
    void setUp() {
        auditLogRepository = mock(AuditLogRepository.class);
        JdbcTemplate jdbcTemplate = mock(JdbcTemplate.class);
        OwnerContextService ownerContextService = mock(OwnerContextService.class);
        PermissionEvaluator permissionEvaluator = mock(PermissionEvaluator.class);
        auditLogService = new AuditLogService(auditLogRepository, jdbcTemplate,
                ownerContextService, permissionEvaluator);
    }

    @Test
    @DisplayName("The composite key (id + createdAt) is fully assigned before save — never in @PrePersist")
    void persist_assignsFullCompositeKeyBeforeSave() {
        UUID orgId = UUID.randomUUID();
        UUID userId = UUID.randomUUID();
        UUID resourceId = UUID.randomUUID();

        auditLogService.recordAuditLog("COMMAND_ISSUE", "MACHINE", resourceId,
                orgId, userId, "10.0.0.1", "test-agent", "{}");

        ArgumentCaptor<AuditLog> captor = ArgumentCaptor.forClass(AuditLog.class);
        verify(auditLogRepository).save(captor.capture());
        AuditLog saved = captor.getValue();

        assertNotNull(saved.getId(), "id must be assigned before save — mutating it in @PrePersist crashes the flush (P16)");
        assertNotNull(saved.getCreatedAt(), "createdAt is part of the composite key and must be assigned before save");
    }

    @Test
    @DisplayName("All audit fields are carried through to the persisted entity")
    void persist_carriesAllFields() {
        UUID orgId = UUID.randomUUID();
        UUID userId = UUID.randomUUID();
        UUID resourceId = UUID.randomUUID();

        auditLogService.recordAuditLog("LOGIN", "USER", resourceId,
                orgId, userId, "10.0.0.2", "agent-x", "{\"detail\":1}");

        ArgumentCaptor<AuditLog> captor = ArgumentCaptor.forClass(AuditLog.class);
        verify(auditLogRepository).save(captor.capture());
        AuditLog saved = captor.getValue();

        assertEquals("LOGIN", saved.getAction());
        assertEquals("USER", saved.getResourceType());
        assertEquals(resourceId, saved.getResourceId());
        assertEquals(orgId, saved.getOrganizationId());
        assertEquals(userId, saved.getUserId());
        assertEquals("10.0.0.2", saved.getIpAddress());
        assertEquals("agent-x", saved.getUserAgent());
        assertEquals("{\"detail\":1}", saved.getDetails());
    }

    @Test
    @DisplayName("The entity has no lifecycle callbacks mutating the key — the P16 landmine stays removed")
    void entity_hasNoPrePersistCallback() {
        for (java.lang.reflect.Method method : AuditLog.class.getDeclaredMethods()) {
            for (java.lang.annotation.Annotation annotation : method.getDeclaredAnnotations()) {
                String name = annotation.annotationType().getSimpleName();
                assertNotEquals("PrePersist", name,
                        "key mutation in lifecycle callbacks crashes the flush (P16) — assign the key before save instead");
                assertNotEquals("PreUpdate", name,
                        "key mutation in lifecycle callbacks crashes the flush (P16) — assign the key before save instead");
            }
        }
    }
}

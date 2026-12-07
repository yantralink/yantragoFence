package com.yantrago.gateway.service;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Unit tests for PendingCommandRegistry entry metadata, expiry and the
 * atomic compare-and-remove.
 *
 * Phase 1: entries older than command.timeout-seconds must not be credited
 * — the backend has already closed the command as TIMEOUT, and crediting a
 * late reply to a newer command would complete it before the device even
 * received it (P13). The remove must be atomic because dispatch runs on a
 * different thread than reply processing.
 */
class PendingCommandRegistryTest {

    private static final long TIMEOUT_SECONDS = 60;

    private PendingCommandRegistry registry;

    private final String imei = "123456789012345";

    @BeforeEach
    void setUp() {
        registry = new PendingCommandRegistry(TIMEOUT_SECONDS);
    }

    @Test
    @DisplayName("register stores type and registration time on the entry")
    void register_shouldStoreEntryMetadata() {
        UUID commandId = UUID.randomUUID();

        registry.register(imei, commandId, "OFF");

        PendingCommandRegistry.PendingEntry entry = registry.get(imei);
        assertNotNull(entry);
        assertEquals(commandId, entry.commandId());
        assertEquals("OFF", entry.commandType());
        assertNotNull(entry.registeredAt());
    }

    @Test
    @DisplayName("removeIfSame removes the entry when it is still the registered one")
    void removeIfSame_shouldRemoveMatchingEntry() {
        UUID commandId = UUID.randomUUID();
        registry.register(imei, commandId, "ON");
        PendingCommandRegistry.PendingEntry entry = registry.get(imei);

        assertTrue(registry.removeIfSame(imei, entry));
        assertNull(registry.get(imei));
    }

    @Test
    @DisplayName("removeIfSame refuses to remove when the entry was overwritten meanwhile")
    void removeIfSame_shouldRefuseStaleEntry() {
        // The P13 race: the reply processor peeked at command A's entry, and
        // before it could remove it, dispatch registered newer command B.
        // Removing A's stale entry must fail — otherwise A's reply would be
        // credited to B.
        UUID commandA = UUID.randomUUID();
        UUID commandB = UUID.randomUUID();
        registry.register(imei, commandA, "OFF");
        PendingCommandRegistry.PendingEntry staleEntry = registry.get(imei);

        registry.register(imei, commandB, "ON");

        assertFalse(registry.removeIfSame(imei, staleEntry));
        // B's entry must still be there, waiting for its own reply.
        assertEquals(commandB, registry.get(imei).commandId());
    }

    @Test
    @DisplayName("removeIfSame returns false when nothing is registered")
    void removeIfSame_shouldReturnFalseWhenEmpty() {
        UUID commandId = UUID.randomUUID();
        registry.register(imei, commandId, "ON");
        PendingCommandRegistry.PendingEntry entry = registry.get(imei);
        registry.removeIfSame(imei, entry);

        assertFalse(registry.removeIfSame(imei, entry));
    }

    @Test
    @DisplayName("an entry older than the timeout is expired")
    void isExpired_shouldExpireEntriesOlderThanTimeout() throws InterruptedException {
        PendingCommandRegistry shortLived = new PendingCommandRegistry(1);
        shortLived.register(imei, UUID.randomUUID(), "ON");
        PendingCommandRegistry.PendingEntry entry = shortLived.get(imei);

        Thread.sleep(1100);

        assertTrue(shortLived.isExpired(entry));
    }

    @Test
    @DisplayName("an entry younger than the timeout is not expired")
    void isExpired_shouldCreditEntriesYoungerThanTimeout() {
        registry.register(imei, UUID.randomUUID(), "OFF");

        assertFalse(registry.isExpired(registry.get(imei)));
    }

    @Test
    @DisplayName("a newer command overwrites the pending entry for the same IMEI")
    void register_shouldOverwritePreviousEntry() {
        UUID first = UUID.randomUUID();
        UUID second = UUID.randomUUID();
        registry.register(imei, first, "OFF");

        registry.register(imei, second, "ON");

        PendingCommandRegistry.PendingEntry entry = registry.get(imei);
        assertEquals(second, entry.commandId());
        assertEquals("ON", entry.commandType());
    }
}

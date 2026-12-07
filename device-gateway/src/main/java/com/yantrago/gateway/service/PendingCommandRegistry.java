package com.yantrago.gateway.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Tracks pending commands by IMEI so that device ACKs can be correlated
 * back to the original commandId.
 *
 * When a command is dispatched to a device, the (imei -> entry) mapping
 * is registered here. When the device replies (ACK/FAILED), the CommandResultService
 * looks up the entry by IMEI and publishes the result to the backend.
 *
 * Only one command can be pending per IMEI at a time. If a new command is
 * dispatched while one is already pending, the old one is overwritten (the
 * backend's timeout mechanism will handle the orphaned command).
 *
 * Phase 1: each entry carries the command type (ON/OFF) and its registration
 * time. An entry older than command.pending-entry-expiry-seconds is expired —
 * it is removed and its reply is not credited, because the backend has already
 * closed that command as TIMEOUT; crediting a late reply to a newer command
 * would complete it before the device even received it (P13).
 *
 * The expiry must be generous — comfortably beyond the backend's worst-case
 * close time (timeout + sweep interval, measured from command creation).
 * The backend is the authoritative decider of lateness: it drops stale
 * results gracefully under the command row lock. If the gateway expired
 * entries too eagerly, a reply arriving in the window between gateway expiry
 * and the backend sweep would be dropped even though the command was still
 * open — a false TIMEOUT for a machine that actually complied.
 */
@Component
public class PendingCommandRegistry {

    private static final Logger log = LoggerFactory.getLogger(PendingCommandRegistry.class);

    /**
     * A pending command awaiting the device's reply.
     *
     * @param commandId the backend command id
     * @param commandType ON or OFF — the direction the device was asked to switch
     * @param registeredAt when the command was dispatched
     */
    public record PendingEntry(UUID commandId, String commandType, Instant registeredAt) {}

    private final ConcurrentHashMap<String, PendingEntry> pendingByImei = new ConcurrentHashMap<>();
    private final long expirySeconds;

    public PendingCommandRegistry(@Value("${command.pending-entry-expiry-seconds:120}") long expirySeconds) {
        this.expirySeconds = expirySeconds;
    }

    /**
     * Registers a pending command for the given IMEI.
     *
     * @param imei the device IMEI
     * @param commandId the command ID being dispatched
     * @param commandType the command direction (ON/OFF)
     */
    public void register(String imei, UUID commandId, String commandType) {
        PendingEntry entry = new PendingEntry(commandId, commandType, Instant.now());
        PendingEntry previous = pendingByImei.put(imei, entry);
        if (previous != null) {
            log.warn("Overwrote pending command for imei={}: old={} new={}", imei, previous.commandId(), commandId);
        }
        log.debug("Registered pending command: imei={} commandId={} type={}", imei, commandId, commandType);
    }

    /**
     * Atomically removes the entry only if it is still the registered one.
     * The reply processor peeks the entry first (direction guard), then
     * removes it — without this atomicity a concurrent dispatch could
     * overwrite the entry between the two steps and the old command's
     * reply would be credited to the new command (P13).
     *
     * @param imei the device IMEI
     * @param entry the entry previously returned by {@link #get(String)}
     * @return true if the entry was removed, false if the registered entry
     *         changed in the meantime (or none exists)
     */
    public boolean removeIfSame(String imei, PendingEntry entry) {
        boolean removed = pendingByImei.remove(imei, entry);
        if (removed) {
            log.debug("Removed pending command: imei={} commandId={}", imei, entry.commandId());
        }
        return removed;
    }

    /**
     * Returns the pending entry for the given IMEI without removing it.
     *
     * @param imei the device IMEI
     * @return the entry, or null if no pending command exists
     */
    public PendingEntry get(String imei) {
        return pendingByImei.get(imei);
    }

    /**
     * An entry older than the expiry is dead: the backend has certainly
     * closed the command as TIMEOUT by then (timeout + sweep interval,
     * measured from creation, is always earlier), so its reply must not be
     * credited — and never to a newer command (P13).
     */
    public boolean isExpired(PendingEntry entry) {
        return entry.registeredAt().plusSeconds(expirySeconds).isBefore(Instant.now());
    }
}

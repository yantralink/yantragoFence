package com.yantrago.api.config;

import com.yantrago.api.exception.CommandInProgressException;
import com.yantrago.api.exception.MachineRegistrationConflictException;
import com.yantrago.api.exception.MachineRegistrationNotFoundException;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;

import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Unit tests for the GlobalExceptionHandler mappings added in Phase 2.
 */
class GlobalExceptionHandlerTest {

    private final GlobalExceptionHandler handler = new GlobalExceptionHandler();

    @Test
    @DisplayName("CommandInProgressException maps to 409 with code COMMAND_IN_PROGRESS")
    void commandInProgress_shouldMapToConflict() {
        ResponseEntity<Map<String, Object>> response = handler.handleCommandInProgress(
                new CommandInProgressException("A command is already in progress for machine: m1"));

        assertEquals(HttpStatus.CONFLICT, response.getStatusCode());
        Map<String, Object> body = response.getBody();
        assertNotNull(body);
        assertEquals(409, body.get("status"));
        assertEquals("COMMAND_IN_PROGRESS", body.get("code"));
        assertEquals("Conflict", body.get("error"));
        assertNotNull(body.get("message"));
        assertNotNull(body.get("timestamp"));
    }

    @Test
    @DisplayName("MachineRegistrationNotFoundException maps to 404")
    void machineRegistrationNotFound_shouldMapToNotFound() {
        ResponseEntity<Map<String, Object>> response = handler.handleMachineRegistrationNotFound(
                new MachineRegistrationNotFoundException("This machine cannot be registered. Please contact your seller."));

        assertEquals(HttpStatus.NOT_FOUND, response.getStatusCode());
        assertNotNull(response.getBody());
        assertEquals(404, response.getBody().get("status"));
    }

    @Test
    @DisplayName("MachineRegistrationConflictException maps to 409 with its error code")
    void machineRegistrationConflict_shouldMapToConflict() {
        ResponseEntity<Map<String, Object>> response = handler.handleMachineRegistrationConflict(
                new MachineRegistrationConflictException("MACHINE_REGISTRATION_PENDING", "Pending"));

        assertEquals(HttpStatus.CONFLICT, response.getStatusCode());
        assertNotNull(response.getBody());
        assertEquals(409, response.getBody().get("status"));
        assertEquals("MACHINE_REGISTRATION_PENDING", response.getBody().get("code"));
    }
}

package com.yantrago.api.config;

import com.yantrago.api.exception.CommandInProgressException;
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
}

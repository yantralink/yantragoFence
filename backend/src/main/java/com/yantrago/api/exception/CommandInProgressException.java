package com.yantrago.api.exception;

/**
 * Thrown when a command is requested for a machine that already has an
 * open command. Mapped to HTTP 409 with error code COMMAND_IN_PROGRESS by
 * GlobalExceptionHandler — a second request must be refused with a clear
 * message instead of corrupting the first command (Phase 2).
 */
public class CommandInProgressException extends RuntimeException {

    public static final String ERROR_CODE = "COMMAND_IN_PROGRESS";

    public CommandInProgressException(String message) {
        super(message);
    }

    public CommandInProgressException(String message, Throwable cause) {
        super(message, cause);
    }
}

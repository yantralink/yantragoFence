package com.yantrago.api.exception;

/**
 * Public machine registration cannot be accepted because of the machine or
 * mobile-number state. Mapped to HTTP 409 by GlobalExceptionHandler.
 */
public class MachineRegistrationConflictException extends RuntimeException {

    private final String errorCode;

    public MachineRegistrationConflictException(String errorCode, String message) {
        super(message);
        this.errorCode = errorCode;
    }

    public String getErrorCode() {
        return errorCode;
    }
}

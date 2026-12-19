package com.yantrago.api.exception;

/**
 * Generic public-machine-registration failure for machines that do not exist,
 * have no active organization, or otherwise cannot be registered. Mapped to
 * 404 so the public API does not reveal inventory or organization state.
 */
public class MachineRegistrationNotFoundException extends RuntimeException {

    public MachineRegistrationNotFoundException(String message) {
        super(message);
    }
}

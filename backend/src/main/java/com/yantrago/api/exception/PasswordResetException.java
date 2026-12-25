package com.yantrago.api.exception;

import org.springframework.http.HttpStatus;

import java.time.Instant;
import java.util.Map;

public class PasswordResetException extends RuntimeException {
    public enum Code {
        VALIDATION_FAILED(HttpStatus.BAD_REQUEST, "Invalid recovery request."),
        OTP_INVALID(HttpStatus.BAD_REQUEST, "Invalid challenge."),
        OTP_EXPIRED(HttpStatus.BAD_REQUEST, "Request a new code."),
        OTP_LOCKED(HttpStatus.BAD_REQUEST, "Too many incorrect attempts. Request a new code."),
        RESET_TOKEN_INVALID(HttpStatus.BAD_REQUEST, "Request a new code to reset your password."),
        PASSWORD_NOT_ALLOWED(HttpStatus.BAD_REQUEST, "Choose a different password."),
        RECOVERY_UNAVAILABLE(HttpStatus.SERVICE_UNAVAILABLE, "Recovery is temporarily unavailable."),
        OTP_RATE_LIMITED(HttpStatus.TOO_MANY_REQUESTS, "Please try again later."),
        RECOVERY_DISABLED(HttpStatus.SERVICE_UNAVAILABLE, "Password recovery is disabled."),
        SMS_UNAVAILABLE(HttpStatus.SERVICE_UNAVAILABLE, "SMS is temporarily unavailable.");

        private final HttpStatus status;
        private final String message;

        Code(HttpStatus status, String message) {
            this.status = status;
            this.message = message;
        }
    }

    private final Code code;
    private final long retryAfter;

    public PasswordResetException(Code code) {
        this(code, 0);
    }

    private PasswordResetException(Code code, long retryAfter) {
        super(code.message);
        this.code = code;
        this.retryAfter = retryAfter;
    }

    public static PasswordResetException limited(long seconds) {
        return new PasswordResetException(Code.OTP_RATE_LIMITED, Math.max(1, seconds));
    }

    public HttpStatus status() { return code.status; }
    public long retryAfter() { return retryAfter; }

    public Map<String, Object> body() {
        return Map.of("timestamp", Instant.now().toString(), "status", status().value(),
                "error", status().getReasonPhrase(), "code", code.name(), "message", getMessage());
    }
}

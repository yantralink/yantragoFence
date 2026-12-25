package com.yantrago.api.dto.auth;

import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;

public record SendOtpRequest(@NotNull @Pattern(regexp = "(?:\\+91)?[6-9][0-9]{9}") String mobileNumber) {
    @Override
    public String toString() {
        return "SendOtpRequest[redacted]";
    }
}

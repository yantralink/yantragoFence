package com.yantrago.api.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.util.UUID;

@Service
public class SmsService {
    private static final Logger log = LoggerFactory.getLogger(SmsService.class);
    private static final String OTP_SUFFIX = " is your OTP to reset your password. It is valid for 5 minutes. "
            + "Do not share this OTP with anyone. - Elecstark Technology https://elecstark.com";
    private static final String NOTICE = "Your password was changed successfully. If you did not do this, "
            + "contact support immediately. - Elecstark Technology";
    private final ThreeBitsSmsClient client;

    // HTTP_SUCCESS confirms transport only, never provider acceptance or handset delivery.
    public enum Outcome { DISABLED, HTTP_SUCCESS, HTTP_ERROR, UNKNOWN }

    public SmsService(ThreeBitsSmsClient client) {
        this.client = client;
    }

    public Outcome sendPasswordResetOtp(String phone, String otp) {
        if (otp == null || !otp.matches("[0-9]{6}")) {
            throw new IllegalArgumentException("A six-digit OTP is required");
        }
        return send(phone, otp + OTP_SUFFIX, "reset-otp");
    }

    public Outcome sendPasswordChangedNotice(String phone) {
        return send(phone, NOTICE, "password-changed");
    }

    private Outcome send(String phone, String message, String purpose) {
        if (phone == null || !phone.matches("[6-9][0-9]{9}")) {
            throw new IllegalArgumentException("A normalized Indian mobile number is required");
        }
        UUID dispatchId = UUID.randomUUID();
        log.debug("SMS dispatchId={} purpose={} started", dispatchId, purpose);
        long start = System.nanoTime();
        Outcome outcome = client.send(phone, message);
        log.info("SMS dispatchId={} purpose={} outcome={} latencyMs={}",
                dispatchId, purpose, outcome, (System.nanoTime() - start) / 1_000_000);
        return outcome;
    }
}

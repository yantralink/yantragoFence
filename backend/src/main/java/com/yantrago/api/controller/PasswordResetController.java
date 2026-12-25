package com.yantrago.api.controller;

import com.yantrago.api.dto.auth.OtpChallengeResponse;
import com.yantrago.api.dto.auth.ResendOtpRequest;
import com.yantrago.api.dto.auth.ResetPasswordRequest;
import com.yantrago.api.dto.auth.ResetPasswordResponse;
import com.yantrago.api.dto.auth.ResetTokenResponse;
import com.yantrago.api.dto.auth.SendOtpRequest;
import com.yantrago.api.dto.auth.VerifyOtpRequest;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.service.PasswordResetService;
import com.yantrago.api.service.RecoveryCompletionService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.apache.http.conn.util.InetAddressUtils;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/auth/forgot-password")
public class PasswordResetController {
    private final PasswordResetService recovery;
    private final RecoveryCompletionService completion;
    private final TrustedProxyResolver proxies;

    public PasswordResetController(PasswordResetService recovery, RecoveryCompletionService completion,
                                   TrustedProxyResolver proxies) {
        this.recovery = recovery;
        this.completion = completion;
        this.proxies = proxies;
    }

    @PostMapping("/send-otp")
    public OtpChallengeResponse send(@Valid @RequestBody SendOtpRequest body, HttpServletRequest request) {
        return recovery.send(body.mobileNumber(), clientIp(request));
    }

    @PostMapping("/resend-otp")
    public OtpChallengeResponse resend(@Valid @RequestBody ResendOtpRequest body, HttpServletRequest request) {
        return recovery.resend(body.challengeId(), clientIp(request));
    }

    @PostMapping("/verify-otp")
    public ResetTokenResponse verify(@Valid @RequestBody VerifyOtpRequest body, HttpServletRequest request) {
        return completion.verify(body, clientIp(request));
    }

    @PostMapping("/reset-password")
    public ResetPasswordResponse reset(@Valid @RequestBody ResetPasswordRequest body, HttpServletRequest request) {
        completion.reset(body, clientIp(request));
        return new ResetPasswordResponse("Password updated successfully.");
    }

    private String clientIp(HttpServletRequest request) {
        String ip = proxies.resolveClientIp(request);
        // Never put arbitrary forwarded header text in Redis keys or the challenge audit column.
        return ip != null && (InetAddressUtils.isIPv4Address(ip) || InetAddressUtils.isIPv6Address(ip))
                ? ip : request.getRemoteAddr();
    }
}

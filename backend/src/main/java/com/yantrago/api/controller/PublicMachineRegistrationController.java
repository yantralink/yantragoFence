package com.yantrago.api.controller;

import com.yantrago.api.dto.machineregistration.CreateMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.MachineRegistrationEligibilityResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationSubmissionResponse;
import com.yantrago.api.security.TrustedProxyResolver;
import com.yantrago.api.service.MachineRegistrationService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Public QR/manual machine-registration endpoints. These paths are permitAll
 * in SecurityConfig and must never expose tenant, customer or IMEI data.
 */
@RestController
@RequestMapping("/api/v1/public/machine-registrations")
public class PublicMachineRegistrationController {

    private final MachineRegistrationService machineRegistrationService;
    private final TrustedProxyResolver trustedProxyResolver;

    public PublicMachineRegistrationController(MachineRegistrationService machineRegistrationService,
                                               TrustedProxyResolver trustedProxyResolver) {
        this.machineRegistrationService = machineRegistrationService;
        this.trustedProxyResolver = trustedProxyResolver;
    }

    @GetMapping("/{machineId}")
    public ResponseEntity<MachineRegistrationEligibilityResponse> checkEligibility(
            @PathVariable String machineId) {
        return ResponseEntity.ok(machineRegistrationService.checkEligibility(machineId));
    }

    @PostMapping
    public ResponseEntity<MachineRegistrationSubmissionResponse> submit(
            @Valid @RequestBody CreateMachineRegistrationRequest request,
            HttpServletRequest servletRequest) {
        String ipAddress = trustedProxyResolver.resolveClientIp(servletRequest);
        String userAgent = servletRequest.getHeader("User-Agent");
        MachineRegistrationSubmissionResponse response =
                machineRegistrationService.submit(request, ipAddress, userAgent);
        return ResponseEntity.status(HttpStatus.CREATED).body(response);
    }
}

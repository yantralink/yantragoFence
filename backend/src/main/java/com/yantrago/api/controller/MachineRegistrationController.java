package com.yantrago.api.controller;

import com.yantrago.api.dto.machineregistration.MachineRegistrationPendingCountResponse;
import com.yantrago.api.dto.machineregistration.MachineRegistrationRequestDto;
import com.yantrago.api.dto.machineregistration.RejectMachineRegistrationRequest;
import com.yantrago.api.dto.machineregistration.UpdateMachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.service.MachineRegistrationReviewService;
import jakarta.validation.Valid;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.UUID;

/**
 * Admin review API for public machine-registration requests. Organization
 * admins act only inside their tenant; super-admin access is read-only.
 */
@RestController
@RequestMapping("/api/v1/machine-registrations")
public class MachineRegistrationController {

    private final MachineRegistrationReviewService reviewService;

    public MachineRegistrationController(MachineRegistrationReviewService reviewService) {
        this.reviewService = reviewService;
    }

    @GetMapping
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','ADMIN','ORG_ADMIN')")
    public ResponseEntity<Page<MachineRegistrationRequestDto>> listRequests(
            @RequestParam(required = false) MachineRegistrationStatus status,
            Pageable pageable) {
        return ResponseEntity.ok(reviewService.listRequests(status, pageable));
    }

    @GetMapping("/pending-count")
    @PreAuthorize("hasAnyRole('SUPER_ADMIN','ADMIN','ORG_ADMIN')")
    public ResponseEntity<MachineRegistrationPendingCountResponse> pendingCount() {
        return ResponseEntity.ok(reviewService.pendingCount());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAnyRole('ADMIN','ORG_ADMIN')")
    public ResponseEntity<MachineRegistrationRequestDto> editRequest(
            @PathVariable UUID id,
            @Valid @RequestBody UpdateMachineRegistrationRequest request) {
        return ResponseEntity.ok(reviewService.editRequest(id, request));
    }

    @PostMapping("/{id}/approve")
    @PreAuthorize("hasAnyRole('ADMIN','ORG_ADMIN')")
    public ResponseEntity<MachineRegistrationRequestDto> approveRequest(@PathVariable UUID id) {
        return ResponseEntity.ok(reviewService.approveRequest(id));
    }

    @PostMapping("/{id}/reject")
    @PreAuthorize("hasAnyRole('ADMIN','ORG_ADMIN')")
    public ResponseEntity<MachineRegistrationRequestDto> rejectRequest(
            @PathVariable UUID id,
            @Valid @RequestBody(required = false) RejectMachineRegistrationRequest request) {
        return ResponseEntity.ok(reviewService.rejectRequest(id, request));
    }
}

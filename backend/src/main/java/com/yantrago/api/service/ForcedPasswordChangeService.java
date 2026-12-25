package com.yantrago.api.service;

import com.yantrago.api.dto.auth.TokenResponse;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.UserRepository;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.UUID;

@Service
public class ForcedPasswordChangeService {

    private static final int MIN_PASSWORD_LENGTH = 6;
    private static final int MAX_PASSWORD_LENGTH = 72;

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final SessionRevocationService sessionRevocationService;
    private final AuthService authService;
    private final boolean forcePasswordChangeEnabled;

    public ForcedPasswordChangeService(UserRepository userRepository,
                                       PasswordEncoder passwordEncoder,
                                       SessionRevocationService sessionRevocationService,
                                       AuthService authService,
                                       @Value("${security.force-password-change.enabled:false}")
                                       boolean forcePasswordChangeEnabled) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.sessionRevocationService = sessionRevocationService;
        this.authService = authService;
        this.forcePasswordChangeEnabled = forcePasswordChangeEnabled;
    }

    @Transactional
    public TokenResponse changePassword(UUID userId, String newPassword, String confirmPassword) {
        validatePasswords(newPassword, confirmPassword);
        User user = userRepository.findLockedById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found"));
        if (!forcePasswordChangeEnabled || !Boolean.TRUE.equals(user.getMustChangePassword())) {
            throw new IllegalStateException("Password change is not required");
        }

        user.setPasswordHash(passwordEncoder.encode(newPassword));
        user.setMustChangePassword(false);
        userRepository.save(user);
        sessionRevocationService.revokeAllSessions(userId);
        return authService.issueTokenPair(user).tokenResponse();
    }

    private void validatePasswords(String newPassword, String confirmPassword) {
        if (newPassword == null || confirmPassword == null) {
            throw new IllegalArgumentException("New password and confirmation are required");
        }
        if (!newPassword.equals(confirmPassword)) {
            throw new IllegalArgumentException("Passwords do not match");
        }
        if (newPassword.length() < MIN_PASSWORD_LENGTH) {
            throw new IllegalArgumentException("Password must be at least 6 characters");
        }
        if (newPassword.length() > MAX_PASSWORD_LENGTH) {
            throw new IllegalArgumentException("Password must be at most 72 characters");
        }
    }
}

package com.yantrago.api.service;

import com.yantrago.api.dto.auth.TokenResponse;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.UserRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.InOrder;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

class ForcedPasswordChangeServiceTest {

    private UserRepository userRepository;
    private PasswordEncoder passwordEncoder;
    private SessionRevocationService sessionRevocationService;
    private AuthService authService;
    private final UUID userId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        userRepository = mock(UserRepository.class);
        passwordEncoder = mock(PasswordEncoder.class);
        sessionRevocationService = mock(SessionRevocationService.class);
        authService = mock(AuthService.class);
    }

    @Test
    @DisplayName("Mismatched password confirmation is rejected")
    void changePassword_mismatch_rejected() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service(true).changePassword(userId, "newpass", "different"));

        assertEquals("Passwords do not match", ex.getMessage());
        verifyNoInteractions(userRepository);
    }

    @Test
    @DisplayName("Password shorter than 6 characters is rejected")
    void changePassword_tooShort_rejected() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service(true).changePassword(userId, "short", "short"));

        assertEquals("Password must be at least 6 characters", ex.getMessage());
    }

    @Test
    @DisplayName("Password longer than 72 characters is rejected")
    void changePassword_tooLong_rejected() {
        String password = "x".repeat(73);

        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class,
                () -> service(true).changePassword(userId, password, password));

        assertEquals("Password must be at most 72 characters", ex.getMessage());
    }

    @Test
    @DisplayName("Successful change clears the mark, revokes old sessions, and returns fresh tokens")
    void changePassword_success_clearsMarkAndReturnsFreshTokens() {
        User user = markedUser();
        TokenResponse freshTokens = new TokenResponse("fresh-access", "fresh-refresh", "Bearer", 900);
        when(userRepository.findLockedById(userId)).thenReturn(Optional.of(user));
        when(passwordEncoder.encode("newpass")).thenReturn("bcrypt-hash");
        when(authService.issueTokenPair(user)).thenReturn(
                new AuthService.IssuedTokenPair(freshTokens, null, "customer"));

        TokenResponse result = service(true).changePassword(userId, "newpass", "newpass");

        assertSame(freshTokens, result);
        assertEquals("bcrypt-hash", user.getPasswordHash());
        assertFalse(user.getMustChangePassword());
        verify(userRepository).save(user);
        InOrder order = inOrder(sessionRevocationService, authService);
        order.verify(sessionRevocationService).revokeAllSessions(userId);
        order.verify(authService).issueTokenPair(user);
    }

    @Test
    @DisplayName("Endpoint is refused when the mark is not set")
    void changePassword_markNotSet_rejected() {
        User user = markedUser();
        user.setMustChangePassword(false);
        when(userRepository.findLockedById(userId)).thenReturn(Optional.of(user));

        assertThrows(IllegalStateException.class,
                () -> service(true).changePassword(userId, "newpass", "newpass"));
    }

    @Test
    @DisplayName("Endpoint is refused when the feature switch is off")
    void changePassword_switchOff_rejectedEvenIfMarkPresent() {
        User user = markedUser();
        when(userRepository.findLockedById(userId)).thenReturn(Optional.of(user));

        assertThrows(IllegalStateException.class,
                () -> service(false).changePassword(userId, "newpass", "newpass"));
    }

    @Test
    @DisplayName("New users default to no forced password change")
    void user_defaultMustChangePassword_isFalse() {
        assertFalse(new User().getMustChangePassword());
    }

    private ForcedPasswordChangeService service(boolean enabled) {
        return new ForcedPasswordChangeService(userRepository, passwordEncoder,
                sessionRevocationService, authService, enabled);
    }

    private User markedUser() {
        User user = new User();
        user.setId(userId);
        user.setMustChangePassword(true);
        return user;
    }
}

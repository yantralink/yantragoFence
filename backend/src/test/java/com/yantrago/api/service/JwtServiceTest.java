package com.yantrago.api.service;

import io.jsonwebtoken.Claims;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class JwtServiceTest {

    private JwtService jwtService;

    @BeforeEach
    void setUp() {
        jwtService = new JwtService();
        ReflectionTestUtils.setField(jwtService, "accessSecret",
                "test-access-secret-at-least-32-characters-long");
        ReflectionTestUtils.setField(jwtService, "refreshSecret",
                "test-refresh-secret-at-least-32-characters-long");
        ReflectionTestUtils.setField(jwtService, "accessTtlSeconds", 900L);
        ReflectionTestUtils.setField(jwtService, "refreshTtlSeconds", 2592000L);
        jwtService.init();
    }

    @Test
    @DisplayName("Access token serializes a true mustChangePassword claim")
    void accessToken_trueClaim_roundTrips() {
        String token = jwtService.generateAccessToken(UUID.randomUUID(), "user@example.com",
                UUID.randomUUID(), "CUSTOMER", "", true);

        Claims claims = jwtService.parseAccessToken(token);

        assertTrue(jwtService.extractMustChangePassword(claims));
    }

    @Test
    @DisplayName("Access token serializes a false mustChangePassword claim")
    void accessToken_falseClaim_roundTrips() {
        String token = jwtService.generateAccessToken(UUID.randomUUID(), "user@example.com",
                UUID.randomUUID(), "CUSTOMER", "", false);

        Claims claims = jwtService.parseAccessToken(token);

        assertFalse(jwtService.extractMustChangePassword(claims));
    }

    @Test
    @DisplayName("Tokens without the claim are treated as not requiring a password change")
    void accessToken_missingClaim_defaultsFalse() {
        String token = jwtService.generateRefreshToken(UUID.randomUUID(), "user@example.com", UUID.randomUUID());

        Claims claims = jwtService.parseRefreshToken(token);

        assertFalse(jwtService.extractMustChangePassword(claims));
    }
}

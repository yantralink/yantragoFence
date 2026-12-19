package com.yantrago.api.service;

import com.yantrago.api.dto.user.CreateUserRequest;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class UserServicePasswordMarkTest {

    @Test
    @DisplayName("Staff user creation never sets the forced customer password-change mark")
    void createUser_staffAccount_mustChangePasswordFalse() {
        UserRepository userRepository = mock(UserRepository.class);
        RoleRepository roleRepository = mock(RoleRepository.class);
        OwnerContextService ownerContextService = mock(OwnerContextService.class);
        PasswordEncoder passwordEncoder = mock(PasswordEncoder.class);
        UUID orgId = UUID.randomUUID();
        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(orgId);
        when(userRepository.findByEmailAndOrganizationId("admin@example.com", orgId))
                .thenReturn(Optional.empty());
        when(passwordEncoder.encode(any())).thenReturn("hashed");
        when(userRepository.saveAndFlush(any())).thenAnswer(invocation -> {
            User user = invocation.getArgument(0);
            user.setId(UUID.randomUUID());
            return user;
        });
        UserService service = new UserService(userRepository, roleRepository, ownerContextService,
                mock(TenantGuard.class), passwordEncoder, mock(JdbcTemplate.class),
                mock(SessionRevocationService.class), mock(UserErasureService.class),
                mock(AuditLogService.class), mock(NotificationPreferenceSeeder.class));

        service.createUser(request());

        ArgumentCaptor<User> captor = ArgumentCaptor.forClass(User.class);
        verify(userRepository).saveAndFlush(captor.capture());
        assertFalse(captor.getValue().getMustChangePassword());
    }

    private CreateUserRequest request() {
        CreateUserRequest request = new CreateUserRequest();
        request.setEmail("admin@example.com");
        request.setPassword("staff-password");
        request.setFullName("Org Admin");
        return request;
    }
}

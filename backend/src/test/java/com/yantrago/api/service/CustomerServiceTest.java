package com.yantrago.api.service;

import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Role;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Optional;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Unit tests for CustomerService customer creation.
 *
 * Regression coverage for the empty notification-settings defect: customer
 * logins were created without any notification preference rows because
 * CustomerService bypassed the seeding that UserService performs. The test
 * verifies the seeder is invoked for the newly created login account.
 */
class CustomerServiceTest {

    private CustomerRepository customerRepository;
    private UserRepository userRepository;
    private RoleRepository roleRepository;
    private OwnerContextService ownerContextService;
    private PasswordEncoder passwordEncoder;
    private NotificationPreferenceSeeder notificationPreferenceSeeder;
    private CustomerService customerService;

    private final UUID orgId = UUID.randomUUID();
    private final UUID newUserId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        customerRepository = mock(CustomerRepository.class);
        userRepository = mock(UserRepository.class);
        roleRepository = mock(RoleRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        passwordEncoder = mock(PasswordEncoder.class);
        notificationPreferenceSeeder = mock(NotificationPreferenceSeeder.class);

        customerService = new CustomerService(customerRepository,
                mock(MachineRepository.class), mock(MachineAssignmentRepository.class),
                userRepository, roleRepository, ownerContextService,
                mock(TenantGuard.class), passwordEncoder, mock(JdbcTemplate.class),
                mock(SessionRevocationService.class), mock(UserErasureService.class),
                mock(AuditLogService.class), notificationPreferenceSeeder,
                mock(SimValidityService.class));

        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(orgId);
        when(customerRepository.findByOrganizationIdAndPhone(any(), any())).thenReturn(Optional.empty());
        when(passwordEncoder.encode(any())).thenReturn("hashed");
        when(roleRepository.findByName("customer")).thenReturn(Optional.of(new Role()));

        User savedUser = new User();
        savedUser.setId(newUserId);
        when(userRepository.saveAndFlush(any())).thenReturn(savedUser);
        when(customerRepository.save(any())).thenAnswer(invocation -> {
            Customer c = invocation.getArgument(0);
            c.setId(UUID.randomUUID());
            return c;
        });
    }

    @Test
    @DisplayName("Creating a customer seeds default notification preferences for the login account")
    void createCustomer_seedsNotificationPreferences() {
        CreateCustomerRequest request = new CreateCustomerRequest();
        request.setName("Test Customer");
        request.setPhone("1111133333");

        customerService.createCustomer(request);

        verify(notificationPreferenceSeeder).seedDefaults(newUserId, orgId);
    }

    @Test
    @DisplayName("Customer record is linked to the seeded login account")
    void createCustomer_linksUserAccount() {
        CreateCustomerRequest request = new CreateCustomerRequest();
        request.setName("Test Customer");
        request.setPhone("1111133333");

        customerService.createCustomer(request);

        verify(customerRepository).save(org.mockito.ArgumentMatchers.argThat(
                c -> newUserId.equals(c.getUserId()) && orgId.equals(c.getOrganizationId())));
    }
}

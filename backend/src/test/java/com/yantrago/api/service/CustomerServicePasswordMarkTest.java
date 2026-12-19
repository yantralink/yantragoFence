package com.yantrago.api.service;

import com.yantrago.api.dto.customer.CreateCustomerRequest;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Role;
import com.yantrago.api.model.User;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.MachineAssignmentRepository;
import com.yantrago.api.repository.MachineRegistrationRequestRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.RoleRepository;
import com.yantrago.api.repository.UserRepository;
import com.yantrago.api.security.TenantGuard;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class CustomerServicePasswordMarkTest {

    private CustomerRepository customerRepository;
    private UserRepository userRepository;
    private RoleRepository roleRepository;
    private OwnerContextService ownerContextService;
    private PasswordEncoder passwordEncoder;
    private SessionRevocationService sessionRevocationService;
    private final UUID orgId = UUID.randomUUID();

    @BeforeEach
    void setUp() {
        customerRepository = mock(CustomerRepository.class);
        userRepository = mock(UserRepository.class);
        roleRepository = mock(RoleRepository.class);
        ownerContextService = mock(OwnerContextService.class);
        passwordEncoder = mock(PasswordEncoder.class);
        sessionRevocationService = mock(SessionRevocationService.class);

        when(ownerContextService.getOrganizationIdOrNull()).thenReturn(orgId);
        when(customerRepository.findByOrganizationIdAndPhone(any(), any())).thenReturn(Optional.empty());
        when(passwordEncoder.encode(any())).thenReturn("hashed");
        when(roleRepository.findByName("customer")).thenReturn(Optional.of(new Role()));
        when(userRepository.saveAndFlush(any())).thenAnswer(invocation -> {
            User user = invocation.getArgument(0);
            user.setId(UUID.randomUUID());
            return user;
        });
        when(customerRepository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));
    }

    @Test
    @DisplayName("Customer creation sets mustChangePassword when the switch is on")
    void createCustomer_switchOn_setsMustChangePassword() {
        service(true).createCustomer(createRequest());

        User createdUser = capturedCreatedUser();
        assertTrue(createdUser.getMustChangePassword());
    }

    @Test
    @DisplayName("Customer creation leaves mustChangePassword false when the switch is off")
    void createCustomer_switchOff_leavesMustChangePasswordFalse() {
        service(false).createCustomer(createRequest());

        User createdUser = capturedCreatedUser();
        assertFalse(createdUser.getMustChangePassword());
    }

    @Test
    @DisplayName("Customer password reset sets mustChangePassword when the switch is on")
    void resetCustomerPassword_switchOn_setsMustChangePassword() {
        Customer customer = customerWithUser();
        User user = user(false);
        when(customerRepository.findById(customer.getId())).thenReturn(Optional.of(customer));
        when(userRepository.findById(customer.getUserId())).thenReturn(Optional.of(user));

        service(true).resetCustomerPassword(customer.getId());

        assertTrue(user.getMustChangePassword());
        verify(userRepository).save(user);
        verify(sessionRevocationService).revokeAllSessions(customer.getUserId());
    }

    @Test
    @DisplayName("Customer password reset leaves mustChangePassword false when the switch is off")
    void resetCustomerPassword_switchOff_leavesMustChangePasswordFalse() {
        Customer customer = customerWithUser();
        User user = user(false);
        when(customerRepository.findById(customer.getId())).thenReturn(Optional.of(customer));
        when(userRepository.findById(customer.getUserId())).thenReturn(Optional.of(user));

        service(false).resetCustomerPassword(customer.getId());

        assertFalse(user.getMustChangePassword());
    }

    private CustomerService service(boolean enabled) {
        return new CustomerService(customerRepository, mock(MachineRepository.class),
                mock(MachineAssignmentRepository.class), userRepository, roleRepository,
                ownerContextService, mock(TenantGuard.class), passwordEncoder, mock(JdbcTemplate.class),
                sessionRevocationService, mock(UserErasureService.class), mock(AuditLogService.class),
                mock(NotificationPreferenceSeeder.class), mock(SimValidityService.class),
                mock(MachineRegistrationRequestRepository.class), enabled);
    }

    private CreateCustomerRequest createRequest() {
        CreateCustomerRequest request = new CreateCustomerRequest();
        request.setName("Test Customer");
        request.setPhone("1111133333");
        return request;
    }

    private User capturedCreatedUser() {
        ArgumentCaptor<User> captor = ArgumentCaptor.forClass(User.class);
        verify(userRepository).saveAndFlush(captor.capture());
        return captor.getValue();
    }

    private Customer customerWithUser() {
        Customer customer = new Customer();
        customer.setId(UUID.randomUUID());
        customer.setOrganizationId(orgId);
        customer.setUserId(UUID.randomUUID());
        return customer;
    }

    private User user(boolean mustChangePassword) {
        User user = new User();
        user.setId(UUID.randomUUID());
        user.setMustChangePassword(mustChangePassword);
        return user;
    }
}

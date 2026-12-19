package com.yantrago.api.service;

import com.yantrago.api.dto.machineregistration.MachineRegistrationRequestDto;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineRegistrationRequest;
import com.yantrago.api.model.MachineRegistrationStatus;
import com.yantrago.api.model.Organization;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.OrganizationRepository;
import org.junit.jupiter.api.Test;

import java.time.LocalDateTime;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class MachineRegistrationRequestMapperTest {

    private final MachineRepository machineRepository = mock(MachineRepository.class);
    private final OrganizationRepository organizationRepository = mock(OrganizationRepository.class);
    private final DeviceRepository deviceRepository = mock(DeviceRepository.class);
    private final CustomerRepository customerRepository = mock(CustomerRepository.class);
    private final MachineRegistrationRequestMapper mapper = new MachineRegistrationRequestMapper(
            machineRepository, organizationRepository, deviceRepository, customerRepository);

    @Test
    void toDto_includesMachineDeviceOrganizationAndSingleNormalizedCustomerMatch() {
        UUID organizationId = UUID.randomUUID();
        UUID machineUuid = UUID.randomUUID();
        MachineRegistrationRequest request = request(organizationId, machineUuid);

        Machine machine = new Machine();
        machine.setId(machineUuid);
        machine.setMachineId("YG000123");
        machine.setName("Fence Machine 1");
        Organization organization = new Organization();
        organization.setId(organizationId);
        organization.setName("Seller Org");
        Device device = new Device();
        device.setMachineId(machineUuid);
        device.setImei("123456789012345");
        Customer customer = new Customer();
        customer.setId(UUID.randomUUID());
        customer.setOrganizationId(organizationId);
        customer.setName("Existing Customer");
        customer.setPhone("+91 98765 43210");

        when(machineRepository.findAllById(any())).thenReturn(List.of(machine));
        when(organizationRepository.findAllById(any())).thenReturn(List.of(organization));
        when(deviceRepository.findByMachineIdIn(any())).thenReturn(List.of(device));
        when(customerRepository.findByOrganizationIdsAndNormalizedPhones(any(), any()))
                .thenReturn(List.of(customer));

        MachineRegistrationRequestDto dto = mapper.toDto(request, true);

        assertEquals("YG000123", dto.machineId());
        assertEquals("Fence Machine 1", dto.machineName());
        assertEquals("123456789012345", dto.imei());
        assertEquals("Seller Org", dto.organizationName());
        assertEquals(1, dto.matchedCustomerCount());
        assertEquals(customer.getId(), dto.matchedCustomerId());
        assertEquals("Existing Customer", dto.matchedCustomerName());
    }

    @Test
    void toDto_hidesOrganizationForOrgAdminAndReportsDuplicateMatchesWithoutChoosingOne() {
        UUID organizationId = UUID.randomUUID();
        UUID machineUuid = UUID.randomUUID();
        MachineRegistrationRequest request = request(organizationId, machineUuid);
        Customer first = customer(organizationId, "+91 98765 43210");
        Customer second = customer(organizationId, "9876543210");

        when(machineRepository.findAllById(any())).thenReturn(List.of());
        when(organizationRepository.findAllById(any())).thenReturn(List.of());
        when(deviceRepository.findByMachineIdIn(any())).thenReturn(List.of());
        when(customerRepository.findByOrganizationIdsAndNormalizedPhones(any(), any()))
                .thenReturn(List.of(first, second));

        MachineRegistrationRequestDto dto = mapper.toDto(request, false);

        assertNull(dto.organizationName());
        assertEquals(2, dto.matchedCustomerCount());
        assertNull(dto.matchedCustomerId());
        assertNull(dto.matchedCustomerName());
    }

    private MachineRegistrationRequest request(UUID organizationId, UUID machineUuid) {
        MachineRegistrationRequest request = new MachineRegistrationRequest();
        request.setId(UUID.randomUUID());
        request.setOrganizationId(organizationId);
        request.setMachineId(machineUuid);
        request.setCustomerName("Request Customer");
        request.setMobileNumber("9876543210");
        request.setStatus(MachineRegistrationStatus.PENDING);
        request.setCreatedAt(LocalDateTime.now());
        request.setUpdatedAt(LocalDateTime.now());
        return request;
    }

    private Customer customer(UUID organizationId, String phone) {
        Customer customer = new Customer();
        customer.setId(UUID.randomUUID());
        customer.setOrganizationId(organizationId);
        customer.setPhone(phone);
        return customer;
    }
}

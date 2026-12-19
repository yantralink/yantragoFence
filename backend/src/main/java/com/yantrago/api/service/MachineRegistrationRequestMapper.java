package com.yantrago.api.service;

import com.yantrago.api.dto.machineregistration.MachineRegistrationRequestDto;
import com.yantrago.api.model.Customer;
import com.yantrago.api.model.Device;
import com.yantrago.api.model.Machine;
import com.yantrago.api.model.MachineRegistrationRequest;
import com.yantrago.api.model.Organization;
import com.yantrago.api.repository.CustomerRepository;
import com.yantrago.api.repository.DeviceRepository;
import com.yantrago.api.repository.MachineRepository;
import com.yantrago.api.repository.OrganizationRepository;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.function.Function;
import java.util.stream.Collectors;

/**
 * Batch-assembles admin registration-request rows without per-row machine,
 * device, organization or customer lookups.
 */
@Component
public class MachineRegistrationRequestMapper {

    private final MachineRepository machineRepository;
    private final OrganizationRepository organizationRepository;
    private final DeviceRepository deviceRepository;
    private final CustomerRepository customerRepository;

    public MachineRegistrationRequestMapper(MachineRepository machineRepository,
                                            OrganizationRepository organizationRepository,
                                            DeviceRepository deviceRepository,
                                            CustomerRepository customerRepository) {
        this.machineRepository = machineRepository;
        this.organizationRepository = organizationRepository;
        this.deviceRepository = deviceRepository;
        this.customerRepository = customerRepository;
    }

    public MachineRegistrationRequestDto toDto(MachineRegistrationRequest request,
                                               boolean includeOrganizationName) {
        return toDtos(List.of(request), includeOrganizationName).get(0);
    }

    public List<MachineRegistrationRequestDto> toDtos(List<MachineRegistrationRequest> requests,
                                                      boolean includeOrganizationName) {
        if (requests.isEmpty()) {
            return List.of();
        }

        List<UUID> machineIds = requests.stream().map(MachineRegistrationRequest::getMachineId).distinct().toList();
        List<UUID> organizationIds = requests.stream().map(MachineRegistrationRequest::getOrganizationId).distinct().toList();
        List<String> mobileNumbers = requests.stream().map(MachineRegistrationRequest::getMobileNumber).distinct().toList();

        Map<UUID, Machine> machines = new HashMap<>();
        machineRepository.findAllById(machineIds).forEach(machine -> machines.put(machine.getId(), machine));
        Map<UUID, Organization> organizations = new HashMap<>();
        organizationRepository.findAllById(organizationIds).forEach(org -> organizations.put(org.getId(), org));
        Map<UUID, Device> devices = deviceRepository.findByMachineIdIn(machineIds).stream()
                .collect(Collectors.toMap(Device::getMachineId, Function.identity(), (first, ignored) -> first));
        Map<String, List<Customer>> customersByOrgAndPhone = findMatchingCustomers(organizationIds, mobileNumbers);

        List<MachineRegistrationRequestDto> rows = new ArrayList<>();
        for (MachineRegistrationRequest request : requests) {
            Machine machine = machines.get(request.getMachineId());
            Organization organization = organizations.get(request.getOrganizationId());
            Device device = devices.get(request.getMachineId());
            List<Customer> matches = customersByOrgAndPhone.getOrDefault(
                    customerKey(request.getOrganizationId(), request.getMobileNumber()), List.of());
            Customer singleMatch = matches.size() == 1 ? matches.get(0) : null;

            rows.add(new MachineRegistrationRequestDto(
                    request.getId(),
                    machine != null ? machine.getMachineId() : null,
                    machine != null ? machine.getName() : null,
                    device != null ? device.getImei() : null,
                    request.getCustomerName(),
                    request.getMobileNumber(),
                    includeOrganizationName && organization != null ? organization.getName() : null,
                    request.getStatus(),
                    request.getCustomerId(),
                    matches.size(),
                    singleMatch != null ? singleMatch.getId() : null,
                    singleMatch != null ? singleMatch.getName() : null,
                    request.getRejectionReason(),
                    request.getCreatedAt(),
                    request.getUpdatedAt(),
                    request.getReviewedAt()));
        }
        return rows;
    }

    private Map<String, List<Customer>> findMatchingCustomers(List<UUID> organizationIds,
                                                              List<String> mobileNumbers) {
        Map<String, List<Customer>> customersByOrgAndPhone = new HashMap<>();
        customerRepository.findByOrganizationIdsAndNormalizedPhones(organizationIds, mobileNumbers)
                .forEach(customer -> {
                    String normalizedPhone = normalizeStoredPhone(customer.getPhone());
                    if (normalizedPhone != null) {
                        customersByOrgAndPhone
                                .computeIfAbsent(customerKey(customer.getOrganizationId(), normalizedPhone),
                                        ignored -> new ArrayList<>())
                                .add(customer);
                    }
                });
        return customersByOrgAndPhone;
    }

    private String customerKey(UUID organizationId, String mobileNumber) {
        return organizationId + "|" + mobileNumber;
    }

    private String normalizeStoredPhone(String phone) {
        if (phone == null) {
            return null;
        }
        String digits = phone.replaceAll("\\D", "");
        String normalized = digits.length() > 10 ? digits.substring(digits.length() - 10) : digits;
        boolean valid = MachineRegistrationService.MOBILE_NUMBER_PATTERN.matcher(normalized).matches();
        return valid ? normalized : null;
    }
}

export type MachineRegistrationStatus = 'PENDING' | 'APPROVED' | 'REJECTED';

export interface MachineRegistrationRequest {
  id: string;
  machineId: string | null;
  machineName: string | null;
  imei: string | null;
  customerName: string;
  mobileNumber: string;
  organizationName: string | null;
  status: MachineRegistrationStatus;
  customerId: string | null;
  matchedCustomerCount: number;
  matchedCustomerId: string | null;
  matchedCustomerName: string | null;
  rejectionReason: string | null;
  createdAt: string;
  updatedAt: string;
  reviewedAt: string | null;
}

export interface PageResponse<T> {
  content: T[];
  totalElements: number;
  totalPages: number;
  number: number;
  size: number;
}

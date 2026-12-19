export interface MachineInventoryItem {
  id: string;
  machineId: string;
  organizationId: string | null;
  customerId: string | null;
  name: string;
  serialNumber?: string;
  model?: string;
  status: string;
  isOnline: boolean;
  imei?: string;
  simNumber?: string;
  simExpiryDate?: string;
  protocolType?: string;
  firmwareVersion?: string;
  organizationName?: string;
  customerName?: string;
}

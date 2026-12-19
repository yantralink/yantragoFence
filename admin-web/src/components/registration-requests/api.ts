import axios from 'axios';
import apiClient from '@/lib/api-client';
import {
  MachineRegistrationRequest,
  MachineRegistrationStatus,
  PageResponse,
} from './types';

export async function fetchRegistrationRequests(
    status: MachineRegistrationStatus | '',
    page: number,
    size: number
): Promise<PageResponse<MachineRegistrationRequest>> {
  const params = new URLSearchParams();
  if (status) params.set('status', status);
  params.set('page', String(page));
  params.set('size', String(size));
  const { data } = await apiClient.get<PageResponse<MachineRegistrationRequest>>(
      `/machine-registrations?${params.toString()}`
  );
  return data;
}

export function registrationRequestErrorMessage(error: unknown, fallback: string): string {
  if (axios.isAxiosError(error)) {
    const message = (error.response?.data as { message?: string } | undefined)?.message;
    if (message) return message;
  }
  return fallback;
}

'use client';

import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Card } from '@/components/ui/card';
import {
  fetchRegistrationRequests,
  registrationRequestErrorMessage,
} from '@/components/registration-requests/api';
import RegistrationRequestTable from '@/components/registration-requests/registration-request-table';
import RegistrationRequestPagination from '@/components/registration-requests/registration-request-pagination';
import { MachineRegistrationStatus } from '@/components/registration-requests/types';

type StatusFilter = MachineRegistrationStatus | '';

const PAGE_SIZE = 20;

export default function SuperAdminRegistrationRequestsPage() {
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('PENDING');
  const [page, setPage] = useState(0);

  const { data: requestsPage, isLoading, error: queryError } = useQuery({
    queryKey: ['machine-registration-requests', 'super-admin', statusFilter, page],
    queryFn: () => fetchRegistrationRequests(statusFilter, page, PAGE_SIZE),
  });

  const requests = requestsPage?.content ?? [];
  const totalElements = requestsPage?.totalElements ?? 0;
  const totalPages = requestsPage?.totalPages ?? 0;
  const queryErrorMessage = queryError
      ? registrationRequestErrorMessage(queryError, 'Could not load registration requests.')
      : null;

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Registration Requests</h1>
          <p className="mt-1 text-sm text-gray-500">Read-only overview across all organizations.</p>
        </div>
        <span className="text-sm text-gray-500">
          {totalElements} request{totalElements !== 1 ? 's' : ''}
        </span>
      </div>

      <Card>
        <div className="max-w-xs">
          <label htmlFor="statusFilter" className="block text-sm font-medium text-gray-700">Status</label>
          <select id="statusFilter" value={statusFilter}
            onChange={(event) => {
              setStatusFilter(event.target.value as StatusFilter);
              setPage(0);
            }}
            className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none">
            <option value="PENDING">Pending</option>
            <option value="APPROVED">Approved</option>
            <option value="REJECTED">Rejected</option>
            <option value="">All statuses</option>
          </select>
        </div>
      </Card>

      {queryErrorMessage && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{queryErrorMessage}</div>}

      <Card title="All Organizations">
        {isLoading ? (
          <p className="text-sm text-gray-500">Loading registration requests...</p>
        ) : requests.length > 0 ? (
          <>
            <RegistrationRequestTable requests={requests} showOrganization={true} />
            <RegistrationRequestPagination page={page} totalPages={totalPages} onPageChange={setPage} />
          </>
        ) : (
          <p className="text-sm text-gray-500">No registration requests found for this filter.</p>
        )}
      </Card>
    </div>
  );
}

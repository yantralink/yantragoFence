'use client';

import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import apiClient from '@/lib/api-client';
import { Card } from '@/components/ui/card';
import {
  fetchRegistrationRequests,
  registrationRequestErrorMessage,
} from '@/components/registration-requests/api';
import RegistrationRequestTable from '@/components/registration-requests/registration-request-table';
import RegistrationRequestPagination from '@/components/registration-requests/registration-request-pagination';
import EditRegistrationRequestDialog from '@/components/registration-requests/edit-registration-request-dialog';
import ApproveRegistrationRequestDialog from '@/components/registration-requests/approve-registration-request-dialog';
import RejectRegistrationRequestDialog from '@/components/registration-requests/reject-registration-request-dialog';
import {
  MachineRegistrationRequest,
  MachineRegistrationStatus,
} from '@/components/registration-requests/types';

type StatusFilter = MachineRegistrationStatus | '';

const PAGE_SIZE = 20;

export default function RegistrationRequestsPage() {
  const queryClient = useQueryClient();
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('PENDING');
  const [page, setPage] = useState(0);
  const [editingRequest, setEditingRequest] = useState<MachineRegistrationRequest | null>(null);
  const [approvingRequest, setApprovingRequest] = useState<MachineRegistrationRequest | null>(null);
  const [rejectingRequest, setRejectingRequest] = useState<MachineRegistrationRequest | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);

  const { data: requestsPage, isLoading, error: queryError } = useQuery({
    queryKey: ['machine-registration-requests', statusFilter, page],
    queryFn: () => fetchRegistrationRequests(statusFilter, page, PAGE_SIZE),
  });

  const refreshRequests = () => {
    void queryClient.invalidateQueries({ queryKey: ['machine-registration-requests'] });
    void queryClient.invalidateQueries({ queryKey: ['machine-registration-pending-count'] });
  };

  const editMutation = useMutation({
    mutationFn: async (input: { id: string; customerName: string; mobileNumber: string }) => {
      const { data } = await apiClient.put<MachineRegistrationRequest>(
          `/machine-registrations/${input.id}`,
          { customerName: input.customerName, mobileNumber: input.mobileNumber }
      );
      return data;
    },
    onSuccess: () => {
      setEditingRequest(null);
      setSuccessMessage('Registration request updated.');
    },
    onSettled: refreshRequests,
  });

  const approveMutation = useMutation({
    mutationFn: async (id: string) => {
      const { data } = await apiClient.post<MachineRegistrationRequest>(`/machine-registrations/${id}/approve`);
      return data;
    },
    onSuccess: () => {
      setApprovingRequest(null);
      setSuccessMessage('Registration approved. The machine has been assigned to the customer.');
    },
    onSettled: refreshRequests,
  });

  const rejectMutation = useMutation({
    mutationFn: async (input: { id: string; reason: string | null }) => {
      const { data } = await apiClient.post<MachineRegistrationRequest>(
          `/machine-registrations/${input.id}/reject`,
          { reason: input.reason }
      );
      return data;
    },
    onSuccess: () => {
      setRejectingRequest(null);
      setSuccessMessage('Registration request rejected.');
    },
    onSettled: refreshRequests,
  });

  const requests = requestsPage?.content ?? [];
  const totalElements = requestsPage?.totalElements ?? 0;
  const totalPages = requestsPage?.totalPages ?? 0;
  const actionPending = editMutation.isPending || approveMutation.isPending || rejectMutation.isPending;
  const queryErrorMessage = queryError
      ? registrationRequestErrorMessage(queryError, 'Could not load registration requests.')
      : null;

  const openEdit = (request: MachineRegistrationRequest) => {
    editMutation.reset();
    setSuccessMessage(null);
    setEditingRequest(request);
  };
  const openApprove = (request: MachineRegistrationRequest) => {
    approveMutation.reset();
    setSuccessMessage(null);
    setApprovingRequest(request);
  };
  const openReject = (request: MachineRegistrationRequest) => {
    rejectMutation.reset();
    setSuccessMessage(null);
    setRejectingRequest(request);
  };

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Registration Requests</h1>
          <p className="mt-1 text-sm text-gray-500">Review public machine registrations before activation.</p>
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
              setSuccessMessage(null);
            }}
            className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none">
            <option value="PENDING">Pending</option>
            <option value="APPROVED">Approved</option>
            <option value="REJECTED">Rejected</option>
            <option value="">All statuses</option>
          </select>
        </div>
      </Card>

      {successMessage && <div className="rounded-md bg-green-50 p-3 text-sm text-green-700">{successMessage}</div>}
      {queryErrorMessage && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{queryErrorMessage}</div>}

      <Card title="Registration Requests">
        {isLoading ? (
          <p className="text-sm text-gray-500">Loading registration requests...</p>
        ) : requests.length > 0 ? (
          <>
            <RegistrationRequestTable
              requests={requests}
              showOrganization={false}
              actionsDisabled={actionPending}
              onEdit={openEdit}
              onApprove={openApprove}
              onReject={openReject}
            />
            <RegistrationRequestPagination page={page} totalPages={totalPages} onPageChange={setPage} />
          </>
        ) : (
          <p className="text-sm text-gray-500">
            {statusFilter === 'PENDING'
                ? 'No pending registration requests. New public registrations will appear here.'
                : 'No registration requests found for this filter.'}
          </p>
        )}
      </Card>

      {editingRequest && (
        <EditRegistrationRequestDialog
          request={editingRequest}
          isSubmitting={editMutation.isPending}
          error={editMutation.error
              ? registrationRequestErrorMessage(editMutation.error, 'Could not update the registration request.')
              : null}
          onClose={() => { editMutation.reset(); setEditingRequest(null); }}
          onSubmit={(customerName, mobileNumber) => editMutation.mutate({
            id: editingRequest.id,
            customerName,
            mobileNumber,
          })}
        />
      )}

      {approvingRequest && (
        <ApproveRegistrationRequestDialog
          request={approvingRequest}
          isSubmitting={approveMutation.isPending}
          error={approveMutation.error
              ? registrationRequestErrorMessage(approveMutation.error, 'Could not approve the registration request.')
              : null}
          onClose={() => { approveMutation.reset(); setApprovingRequest(null); }}
          onConfirm={() => approveMutation.mutate(approvingRequest.id)}
        />
      )}

      {rejectingRequest && (
        <RejectRegistrationRequestDialog
          request={rejectingRequest}
          isSubmitting={rejectMutation.isPending}
          error={rejectMutation.error
              ? registrationRequestErrorMessage(rejectMutation.error, 'Could not reject the registration request.')
              : null}
          onClose={() => { rejectMutation.reset(); setRejectingRequest(null); }}
          onSubmit={(reason) => rejectMutation.mutate({ id: rejectingRequest.id, reason })}
        />
      )}
    </div>
  );
}

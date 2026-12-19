'use client';

import { MachineRegistrationRequest } from './types';

const STATUS_COLORS: Record<MachineRegistrationRequest['status'], string> = {
  PENDING: 'bg-amber-100 text-amber-800',
  APPROVED: 'bg-green-100 text-green-700',
  REJECTED: 'bg-red-100 text-red-700',
};

const headerClass = 'px-4 py-2 text-left text-xs font-medium uppercase text-gray-500';

function formatDate(value: string | null): string {
  if (!value) return '—';
  return new Date(value).toLocaleString('en-IN', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

function isOldPendingRequest(request: MachineRegistrationRequest): boolean {
  const ageMilliseconds = Date.now() - new Date(request.createdAt).getTime();
  return request.status === 'PENDING' && ageMilliseconds > 3 * 24 * 60 * 60 * 1000;
}

interface RegistrationRequestTableProps {
  requests: MachineRegistrationRequest[];
  showOrganization: boolean;
  actionsDisabled?: boolean;
  onEdit?: (request: MachineRegistrationRequest) => void;
  onApprove?: (request: MachineRegistrationRequest) => void;
  onReject?: (request: MachineRegistrationRequest) => void;
}

export default function RegistrationRequestTable({
  requests,
  showOrganization,
  actionsDisabled = false,
  onEdit,
  onApprove,
  onReject,
}: RegistrationRequestTableProps) {
  const showActions = Boolean(onEdit && onApprove && onReject);

  return (
    <div className="overflow-x-auto">
      <table className="min-w-full divide-y divide-gray-200">
        <thead>
          <tr>
            <th className={headerClass}>Machine</th>
            <th className={headerClass}>Customer</th>
            {showOrganization && <th className={headerClass}>Organization</th>}
            <th className={headerClass}>Customer match</th>
            <th className={headerClass}>Status</th>
            <th className={headerClass}>Submitted</th>
            <th className={headerClass}>Reviewed / reason</th>
            {showActions && <th className={headerClass}>Actions</th>}
          </tr>
        </thead>
        <tbody className="divide-y divide-gray-200">
          {requests.map((request) => {
            const oldPending = isOldPendingRequest(request);
            return (
              <tr key={request.id} className={oldPending ? 'bg-amber-50/60' : ''}>
                <td className="px-4 py-3 text-sm">
                  <div className="font-mono font-medium text-gray-900">{request.machineId || '—'}</div>
                  <div className="text-xs text-gray-600">{request.machineName || 'Machine unavailable'}</div>
                  <div className="text-xs text-gray-400">IMEI: {request.imei || '—'}</div>
                </td>
                <td className="px-4 py-3 text-sm">
                  <div className="font-medium text-gray-900">{request.customerName}</div>
                  <div className="text-xs text-gray-600">{request.mobileNumber}</div>
                </td>
                {showOrganization && (
                  <td className="px-4 py-3 text-sm text-gray-600">{request.organizationName || '—'}</td>
                )}
                <td className="px-4 py-3 text-sm">
                  {request.matchedCustomerCount > 1 ? (
                    <span className="inline-flex rounded-full bg-red-100 px-2 py-1 text-xs font-medium text-red-700">
                      Duplicate customers
                    </span>
                  ) : request.matchedCustomerCount === 1 ? (
                    <div>
                      <span className="inline-flex rounded-full bg-blue-100 px-2 py-1 text-xs font-medium text-blue-700">
                        Existing customer
                      </span>
                      <div className="mt-1 text-xs text-gray-600">{request.matchedCustomerName || '—'}</div>
                    </div>
                  ) : (
                    <span className="inline-flex rounded-full bg-gray-100 px-2 py-1 text-xs font-medium text-gray-700">
                      New customer
                    </span>
                  )}
                </td>
                <td className="px-4 py-3 text-sm">
                  <span className={`inline-flex rounded-full px-2 py-1 text-xs font-medium ${STATUS_COLORS[request.status]}`}>
                    {request.status}
                  </span>
                  {oldPending && (
                    <div className="mt-1 inline-flex rounded-full bg-red-100 px-2 py-1 text-xs font-medium text-red-700">
                      3+ days old
                    </div>
                  )}
                </td>
                <td className="px-4 py-3 text-sm text-gray-600">{formatDate(request.createdAt)}</td>
                <td className="px-4 py-3 text-sm text-gray-600">
                  <div>{formatDate(request.reviewedAt)}</div>
                  {request.rejectionReason && (
                    <div className="mt-1 max-w-xs text-xs text-red-600" title={request.rejectionReason}>
                      {request.rejectionReason}
                    </div>
                  )}
                </td>
                {showActions && (
                  <td className="px-4 py-3 text-sm">
                    {request.status === 'PENDING' ? (
                      <div className="flex gap-2">
                        <button type="button" onClick={() => onEdit?.(request)} disabled={actionsDisabled}
                          className="text-blue-600 hover:text-blue-800 disabled:opacity-50">
                          Edit
                        </button>
                        <button type="button" onClick={() => onApprove?.(request)} disabled={actionsDisabled}
                          className="text-green-600 hover:text-green-800 disabled:opacity-50">
                          Approve
                        </button>
                        <button type="button" onClick={() => onReject?.(request)} disabled={actionsDisabled}
                          className="text-red-600 hover:text-red-800 disabled:opacity-50">
                          Reject
                        </button>
                      </div>
                    ) : (
                      <span className="text-xs text-gray-400">—</span>
                    )}
                  </td>
                )}
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

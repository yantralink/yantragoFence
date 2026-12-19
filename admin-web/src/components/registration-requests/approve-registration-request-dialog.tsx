'use client';

import RegistrationRequestDialogShell from './registration-request-dialog-shell';
import { MachineRegistrationRequest } from './types';

interface ApproveRegistrationRequestDialogProps {
  request: MachineRegistrationRequest;
  isSubmitting: boolean;
  error: string | null;
  onClose: () => void;
  onConfirm: () => void;
}

export default function ApproveRegistrationRequestDialog({
  request,
  isSubmitting,
  error,
  onClose,
  onConfirm,
}: ApproveRegistrationRequestDialogProps) {
  return (
    <RegistrationRequestDialogShell
      title="Approve registration request"
      description={`Approve machine ${request.machineId || '—'} for ${request.customerName}?`}
      onClose={onClose}
    >
      <div className="space-y-4">
        <div className="rounded-md bg-gray-50 p-3 text-sm text-gray-700">
          <div><span className="font-medium">Mobile:</span> {request.mobileNumber}</div>
          <div className="mt-1"><span className="font-medium">Machine:</span> {request.machineName || '—'}</div>
        </div>

        {request.matchedCustomerCount > 1 ? (
          <div className="rounded-md bg-red-50 p-3 text-sm text-red-700">
            More than one customer uses this mobile number. Approval will fail until the duplicate customer records are fixed.
          </div>
        ) : request.matchedCustomerCount === 1 ? (
          <div className="rounded-md bg-blue-50 p-3 text-sm text-blue-700">
            The existing customer {request.matchedCustomerName || 'matched by mobile number'} will be reused and this machine will be added to them.
          </div>
        ) : (
          <div className="rounded-md bg-blue-50 p-3 text-sm text-blue-700">
            A new customer account will be created and the machine will be assigned to it.
          </div>
        )}

        <p className="text-sm text-gray-600">
          Approval activates the machine assignment immediately. Verify the customer details before continuing.
        </p>

        {error && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{error}</div>}

        <div className="flex justify-end gap-2">
          <button type="button" onClick={onClose} disabled={isSubmitting}
            className="rounded-md border border-gray-300 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:opacity-50">
            Cancel
          </button>
          <button type="button" onClick={onConfirm} disabled={isSubmitting}
            className="rounded-md bg-green-600 px-4 py-2 text-sm font-medium text-white hover:bg-green-700 disabled:opacity-50">
            {isSubmitting ? 'Approving...' : 'Approve'}
          </button>
        </div>
      </div>
    </RegistrationRequestDialogShell>
  );
}

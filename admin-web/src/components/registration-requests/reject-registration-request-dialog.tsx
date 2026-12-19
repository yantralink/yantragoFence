'use client';

import { FormEvent, useState } from 'react';
import RegistrationRequestDialogShell from './registration-request-dialog-shell';
import { MachineRegistrationRequest } from './types';

interface RejectRegistrationRequestDialogProps {
  request: MachineRegistrationRequest;
  isSubmitting: boolean;
  error: string | null;
  onClose: () => void;
  onSubmit: (reason: string | null) => void;
}

export default function RejectRegistrationRequestDialog({
  request,
  isSubmitting,
  error,
  onClose,
  onSubmit,
}: RejectRegistrationRequestDialogProps) {
  const [reason, setReason] = useState('');

  const handleSubmit = (event: FormEvent) => {
    event.preventDefault();
    const trimmedReason = reason.trim();
    onSubmit(trimmedReason || null);
  };

  return (
    <RegistrationRequestDialogShell
      title="Reject registration request"
      description={`Reject the registration for machine ${request.machineId || '—'}? No customer or machine data will change.`}
      onClose={onClose}
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        <div>
          <label htmlFor="rejectionReason" className="block text-sm font-medium text-gray-700">
            Reason <span className="font-normal text-gray-500">(optional)</span>
          </label>
          <textarea id="rejectionReason" value={reason} onChange={(event) => setReason(event.target.value)}
            className="mt-1 block min-h-24 w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none"
            maxLength={500} placeholder="Example: customer asked to cancel the registration" />
          <p className="mt-1 text-xs text-gray-500">Rejected requests are deleted automatically after 7 days.</p>
        </div>
        {error && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{error}</div>}
        <div className="flex justify-end gap-2">
          <button type="button" onClick={onClose} disabled={isSubmitting}
            className="rounded-md border border-gray-300 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:opacity-50">
            Cancel
          </button>
          <button type="submit" disabled={isSubmitting}
            className="rounded-md bg-red-600 px-4 py-2 text-sm font-medium text-white hover:bg-red-700 disabled:opacity-50">
            {isSubmitting ? 'Rejecting...' : 'Reject request'}
          </button>
        </div>
      </form>
    </RegistrationRequestDialogShell>
  );
}

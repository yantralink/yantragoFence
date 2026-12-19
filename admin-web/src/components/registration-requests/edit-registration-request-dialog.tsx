'use client';

import { FormEvent, useState } from 'react';
import RegistrationRequestDialogShell from './registration-request-dialog-shell';
import { MachineRegistrationRequest } from './types';

const MOBILE_NUMBER_PATTERN = /^[6-9]\d{9}$/;

function normalizeMobileNumber(value: string): string {
  const digits = value.replace(/\D/g, '');
  return digits.length > 10 ? digits.slice(-10) : digits;
}

interface EditRegistrationRequestDialogProps {
  request: MachineRegistrationRequest;
  isSubmitting: boolean;
  error: string | null;
  onClose: () => void;
  onSubmit: (customerName: string, mobileNumber: string) => void;
}

export default function EditRegistrationRequestDialog({
  request,
  isSubmitting,
  error,
  onClose,
  onSubmit,
}: EditRegistrationRequestDialogProps) {
  const [customerName, setCustomerName] = useState(request.customerName);
  const [mobileNumber, setMobileNumber] = useState(request.mobileNumber);
  const [validationError, setValidationError] = useState<string | null>(null);

  const handleSubmit = (event: FormEvent) => {
    event.preventDefault();
    const trimmedName = customerName.trim();
    const normalizedMobile = normalizeMobileNumber(mobileNumber);
    if (trimmedName.length < 2 || trimmedName.length > 255) {
      setValidationError('Customer name must be between 2 and 255 characters.');
      return;
    }
    if (!MOBILE_NUMBER_PATTERN.test(normalizedMobile)) {
      setValidationError('Enter a valid 10-digit Indian mobile number.');
      return;
    }
    setValidationError(null);
    onSubmit(trimmedName, mobileNumber);
  };

  const inputClass = 'mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none';
  const shownError = validationError || error;

  return (
    <RegistrationRequestDialogShell
      title="Edit registration request"
      description={`Correct the customer details for machine ${request.machineId || '—'} before approval.`}
      onClose={onClose}
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        <div>
          <label htmlFor="editCustomerName" className="block text-sm font-medium text-gray-700">Customer name</label>
          <input id="editCustomerName" value={customerName} onChange={(event) => setCustomerName(event.target.value)}
            className={inputClass} required minLength={2} maxLength={255} />
        </div>
        <div>
          <label htmlFor="editMobileNumber" className="block text-sm font-medium text-gray-700">Mobile number</label>
          <input id="editMobileNumber" value={mobileNumber} onChange={(event) => setMobileNumber(event.target.value)}
            className={inputClass} required inputMode="tel" maxLength={50} />
          <p className="mt-1 text-xs text-gray-500">The backend validates existing customers and login-ID conflicts again.</p>
        </div>
        {shownError && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{shownError}</div>}
        <div className="flex justify-end gap-2">
          <button type="button" onClick={onClose} disabled={isSubmitting}
            className="rounded-md border border-gray-300 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:opacity-50">
            Cancel
          </button>
          <button type="submit" disabled={isSubmitting}
            className="rounded-md bg-primary px-4 py-2 text-sm font-medium text-white hover:bg-primary-dark disabled:opacity-50">
            {isSubmitting ? 'Saving...' : 'Save changes'}
          </button>
        </div>
      </form>
    </RegistrationRequestDialogShell>
  );
}

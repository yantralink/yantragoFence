'use client';

import { FormEvent, useState } from 'react';

export interface RenewSimPlanMachine {
  id: string;
  machineId: string;
  name: string;
  simNumber?: string;
  simExpiryDate?: string;
}

export interface RenewSimPlanValues {
  amount: number;
  currency: string;
  provider?: string;
  planName?: string;
  validUntil: string;
}

interface RenewSimPlanDialogProps {
  machine: RenewSimPlanMachine;
  isPending: boolean;
  onClose: () => void;
  onSubmit: (values: RenewSimPlanValues) => Promise<void>;
}

function todayDateInputValue(): string {
  const now = new Date();
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, '0');
  const day = String(now.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function formatDisplayDate(value?: string): string {
  if (!value) return '—';
  return new Intl.DateTimeFormat('en-GB', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
  }).format(new Date(`${value}T00:00:00`));
}

export default function RenewSimPlanDialog({ machine, isPending, onClose, onSubmit }: RenewSimPlanDialogProps) {
  const [amount, setAmount] = useState('');
  const [currency, setCurrency] = useState('INR');
  const [provider, setProvider] = useState('');
  const [planName, setPlanName] = useState('1 Year SIM Plan');
  const [validUntil, setValidUntil] = useState('');
  const [formError, setFormError] = useState<string | null>(null);

  const handleSubmit = async (event: FormEvent) => {
    event.preventDefault();
    setFormError(null);

    const numericAmount = Number(amount);
    if (!Number.isFinite(numericAmount) || numericAmount <= 0) {
      setFormError('Amount is required and must be greater than zero.');
      return;
    }
    if (!/^[A-Za-z]{3}$/.test(currency.trim())) {
      setFormError('Currency must be a 3-letter code, for example INR.');
      return;
    }
    if (!validUntil) {
      setFormError('Plan end date is required.');
      return;
    }
    if (validUntil <= todayDateInputValue()) {
      setFormError('Plan end date must be a future date.');
      return;
    }

    try {
      await onSubmit({
        amount: numericAmount,
        currency: currency.trim().toUpperCase(),
        provider: provider.trim() || undefined,
        planName: planName.trim() || undefined,
        validUntil,
      });
    } catch (err: any) {
      setFormError(err?.response?.data?.message || 'Failed to renew SIM plan.');
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4" role="dialog" aria-modal="true">
      <div className="w-full max-w-lg rounded-lg bg-white p-6 shadow-xl">
        <div className="mb-4 flex items-start justify-between">
          <div>
            <h2 className="text-lg font-semibold text-gray-900">Renew SIM Plan</h2>
            <p className="mt-1 text-sm text-gray-500">Enter the purchased plan end date exactly as provided by the SIM provider.</p>
          </div>
          <button type="button" onClick={onClose} disabled={isPending} className="text-gray-400 hover:text-gray-600" aria-label="Close">
            ×
          </button>
        </div>

        <div className="mb-4 grid grid-cols-2 gap-3 rounded-md bg-gray-50 p-3 text-sm">
          <div>
            <p className="text-xs text-gray-500">Machine ID</p>
            <p className="font-mono text-gray-900">{machine.machineId}</p>
          </div>
          <div>
            <p className="text-xs text-gray-500">Machine Name</p>
            <p className="text-gray-900">{machine.name}</p>
          </div>
          <div>
            <p className="text-xs text-gray-500">SIM Number</p>
            <p className="text-gray-900">{machine.simNumber || '—'}</p>
          </div>
          <div>
            <p className="text-xs text-gray-500">Current SIM Expire</p>
            <p className="text-gray-900">{formatDisplayDate(machine.simExpiryDate)}</p>
          </div>
        </div>

        {formError && <div className="mb-4 rounded-md bg-red-50 p-3 text-sm text-red-600">{formError}</div>}

        <form onSubmit={handleSubmit} className="space-y-4">
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="block text-sm font-medium text-gray-700">Amount *</label>
              <input type="number" min="0.01" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} required
                className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none" />
            </div>
            <div>
              <label className="block text-sm font-medium text-gray-700">Currency</label>
              <input value={currency} onChange={(e) => setCurrency(e.target.value)} maxLength={3}
                className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm uppercase focus:border-primary focus:outline-none" />
            </div>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="block text-sm font-medium text-gray-700">Provider</label>
              <input value={provider} onChange={(e) => setProvider(e.target.value)} placeholder="JIO, Airtel..."
                className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none" />
            </div>
            <div>
              <label className="block text-sm font-medium text-gray-700">Plan Name</label>
              <input value={planName} onChange={(e) => setPlanName(e.target.value)}
                className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none" />
            </div>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700">New Plan End Date *</label>
            <input type="date" value={validUntil} onChange={(e) => setValidUntil(e.target.value)} required
              className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none" />
            <p className="mt-1 text-xs text-gray-500">Manual entry only. Existing validity will not be reduced.</p>
          </div>

          <div className="flex justify-end gap-2 pt-2">
            <button type="button" onClick={onClose} disabled={isPending}
              className="rounded-md border border-gray-300 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:opacity-50">
              Cancel
            </button>
            <button type="submit" disabled={isPending}
              className="rounded-md bg-primary px-4 py-2 text-sm font-medium text-white hover:bg-primary-dark disabled:opacity-50">
              {isPending ? 'Renewing...' : 'Renew Plan'}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}

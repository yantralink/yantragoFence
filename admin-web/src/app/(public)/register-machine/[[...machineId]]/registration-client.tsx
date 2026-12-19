'use client';

import axios from 'axios';
import { FormEvent, useCallback, useEffect, useRef, useState } from 'react';

const CONFIGURED_API_URL = (process.env.NEXT_PUBLIC_API_URL || 'http://localhost:8080').replace(/\/+$/, '');
const API_BASE_URL = CONFIGURED_API_URL.endsWith('/api/v1')
    ? CONFIGURED_API_URL
    : `${CONFIGURED_API_URL}/api/v1`;
const publicApiClient = axios.create({
  baseURL: API_BASE_URL,
  timeout: 30000,
  headers: {
    'Content-Type': 'application/json',
    Accept: 'application/json',
  },
});
const MACHINE_ID_PATTERN = /^YG\d{6}$/;
const MOBILE_NUMBER_PATTERN = /^[6-9]\d{9}$/;
const GENERIC_MACHINE_MESSAGE = 'This machine cannot be registered. Please contact your seller.';
const ALREADY_REGISTERED_MESSAGE = 'This machine is already registered.';
const PENDING_MESSAGE = 'A registration request for this machine is already waiting for approval.';
const DEFAULT_SUCCESS_MESSAGE = 'Registration submitted successfully. Your machine will be activated after admin approval.';

type EligibilityStatus = 'ELIGIBLE' | 'ALREADY_REGISTERED' | 'PENDING';
type ViewState =
    | 'enter-machine'
    | 'checking'
    | 'eligible'
    | 'already-registered'
    | 'pending'
    | 'unavailable'
    | 'lookup-error'
    | 'submitted';

interface EligibilityResponse {
  machineId: string;
  status: EligibilityStatus;
}

interface MachineRegistrationClientProps {
  initialMachineId: string | null;
}

function normalizeMachineId(value: string): string {
  return value.trim().toUpperCase();
}

function normalizeMobileNumber(value: string): string {
  const digits = value.replace(/\D/g, '');
  return digits.length > 10 ? digits.slice(-10) : digits;
}

function responseMessage(error: unknown, fallback: string): string {
  if (axios.isAxiosError(error)) {
    const message = (error.response?.data as { message?: string } | undefined)?.message;
    if (message) return message;
    if (error.response?.status === 429) return 'Too many attempts. Please wait a minute and try again.';
  }
  return fallback;
}

export default function MachineRegistrationClient({ initialMachineId }: MachineRegistrationClientProps) {
  const machineIdLocked = Boolean(initialMachineId);
  const [viewState, setViewState] = useState<ViewState>(initialMachineId ? 'checking' : 'enter-machine');
  const [machineIdInput, setMachineIdInput] = useState(initialMachineId || '');
  const [checkedMachineId, setCheckedMachineId] = useState<string | null>(null);
  const [customerName, setCustomerName] = useState('');
  const [mobileNumber, setMobileNumber] = useState('');
  const [lookupMessage, setLookupMessage] = useState<string | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const initialCheckStartedFor = useRef<string | null>(null);

  const checkEligibility = useCallback(async (value: string) => {
    const normalizedMachineId = normalizeMachineId(value);
    setLookupMessage(null);
    setFormError(null);

    if (!MACHINE_ID_PATTERN.test(normalizedMachineId)) {
      setCheckedMachineId(null);
      if (machineIdLocked) {
        setViewState('unavailable');
      } else {
        setLookupMessage('Enter a valid Machine ID in the format YG000000.');
        setViewState('enter-machine');
      }
      return;
    }

    setMachineIdInput(normalizedMachineId);
    setViewState('checking');
    try {
      const { data } = await publicApiClient.get<EligibilityResponse>(
          `/public/machine-registrations/${encodeURIComponent(normalizedMachineId)}`
      );
      setCheckedMachineId(data.machineId);
      if (data.status === 'ELIGIBLE') {
        setViewState('eligible');
      } else if (data.status === 'ALREADY_REGISTERED') {
        setViewState('already-registered');
      } else {
        setViewState('pending');
      }
    } catch (error) {
      setCheckedMachineId(normalizedMachineId);
      if (axios.isAxiosError(error) && error.response?.status === 404) {
        setViewState('unavailable');
      } else {
        setLookupMessage(responseMessage(error, 'Could not check the machine right now. Check your connection and try again.'));
        setViewState('lookup-error');
      }
    }
  }, [machineIdLocked]);

  useEffect(() => {
    if (!initialMachineId || initialCheckStartedFor.current === initialMachineId) return;
    initialCheckStartedFor.current = initialMachineId;
    void checkEligibility(initialMachineId);
  }, [initialMachineId, checkEligibility]);

  const handleCheckSubmit = (event: FormEvent) => {
    event.preventDefault();
    void checkEligibility(machineIdInput);
  };

  const resetMachineEntry = () => {
    setViewState('enter-machine');
    setMachineIdInput('');
    setCheckedMachineId(null);
    setLookupMessage(null);
    setFormError(null);
    setSuccessMessage(null);
  };

  const handleRegistrationSubmit = async (event: FormEvent) => {
    event.preventDefault();
    if (!checkedMachineId) return;

    const trimmedName = customerName.trim();
    const normalizedMobile = normalizeMobileNumber(mobileNumber);
    if (trimmedName.length < 2 || trimmedName.length > 255) {
      setFormError('Customer name must be between 2 and 255 characters.');
      return;
    }
    if (!MOBILE_NUMBER_PATTERN.test(normalizedMobile)) {
      setFormError('Enter a valid 10-digit Indian mobile number.');
      return;
    }

    setFormError(null);
    setIsSubmitting(true);
    try {
      const { data } = await publicApiClient.post<{ message?: string }>(
          '/public/machine-registrations',
          {
            machineId: checkedMachineId,
            customerName: trimmedName,
            mobileNumber,
          }
      );
      setSuccessMessage(data.message || DEFAULT_SUCCESS_MESSAGE);
      setViewState('submitted');
    } catch (error) {
      const code = axios.isAxiosError(error)
          ? (error.response?.data as { code?: string } | undefined)?.code
          : undefined;
      if (code === 'MACHINE_ALREADY_REGISTERED') {
        setViewState('already-registered');
      } else if (code === 'MACHINE_REGISTRATION_PENDING') {
        setViewState('pending');
      } else if (axios.isAxiosError(error) && error.response?.status === 404) {
        setViewState('unavailable');
      } else {
        setFormError(responseMessage(error, 'Could not submit the registration right now. Check your connection and try again.'));
      }
    } finally {
      setIsSubmitting(false);
    }
  };

  const inputClass = 'mt-1 block w-full rounded-md border border-gray-300 px-3 py-3 text-base focus:border-primary focus:outline-none';
  const readonlyInputClass = 'mt-1 block w-full rounded-md border border-gray-200 bg-gray-100 px-3 py-3 font-mono text-base text-gray-700';
  const showMachineSummary = viewState !== 'enter-machine' && (checkedMachineId || machineIdInput);
  const canChangeMachine = !machineIdLocked && viewState !== 'enter-machine' && viewState !== 'checking';

  return (
    <main className="min-h-screen bg-gradient-to-b from-blue-50 to-gray-100 px-4 py-6">
      <div className="mx-auto w-full max-w-md">
        <div className="mb-6 text-center">
          <div className="text-3xl font-bold text-primary">YantraGO</div>
          <p className="mt-1 text-sm text-gray-600">Fencing machine registration</p>
        </div>

        <div className="rounded-xl bg-white p-5 shadow-lg">
          <h1 className="text-xl font-semibold text-gray-900">Register your machine</h1>
          <p className="mt-1 text-sm text-gray-500">
            Enter your details. Your machine will be activated after admin approval.
          </p>

          {viewState === 'enter-machine' && !machineIdLocked && (
            <form onSubmit={handleCheckSubmit} className="mt-5 space-y-4">
              <div>
                <label htmlFor="machineId" className="block text-sm font-medium text-gray-700">Machine ID</label>
                <input id="machineId" value={machineIdInput} onChange={(event) => setMachineIdInput(event.target.value)}
                  className={inputClass} placeholder="YG000123" autoCapitalize="characters" autoComplete="off" required />
                <p className="mt-1 text-xs text-gray-500">Find the Machine ID printed below the QR code on your sticker.</p>
              </div>
              {lookupMessage && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{lookupMessage}</div>}
              <button type="submit" className="w-full rounded-md bg-primary px-4 py-3 font-medium text-white hover:bg-primary-dark">
                Check Machine
              </button>
            </form>
          )}

          {showMachineSummary && (
            <div className="mt-5">
              <label className="block text-sm font-medium text-gray-700">Machine ID</label>
              <input value={checkedMachineId || normalizeMachineId(machineIdInput)} readOnly disabled
                className={readonlyInputClass} aria-label="Machine ID" />
            </div>
          )}

          {viewState === 'checking' && (
            <div className="mt-5 rounded-md bg-blue-50 p-4 text-center text-sm text-blue-700">
              Checking machine details...
            </div>
          )}

          {viewState === 'unavailable' && (
            <div className="mt-5 rounded-md bg-red-50 p-4 text-sm text-red-700">{GENERIC_MACHINE_MESSAGE}</div>
          )}

          {viewState === 'already-registered' && (
            <div className="mt-5 rounded-md bg-amber-50 p-4 text-sm text-amber-800">{ALREADY_REGISTERED_MESSAGE}</div>
          )}

          {viewState === 'pending' && (
            <div className="mt-5 rounded-md bg-amber-50 p-4 text-sm text-amber-800">{PENDING_MESSAGE}</div>
          )}

          {viewState === 'lookup-error' && (
            <div className="mt-5 space-y-3">
              <div className="rounded-md bg-red-50 p-4 text-sm text-red-700">{lookupMessage}</div>
              <button type="button" onClick={() => void checkEligibility(machineIdInput)}
                className="w-full rounded-md border border-primary px-4 py-3 font-medium text-primary hover:bg-blue-50">
                Retry
              </button>
            </div>
          )}

          {viewState === 'eligible' && (
            <form onSubmit={handleRegistrationSubmit} className="mt-5 space-y-4">
              <div>
                <label htmlFor="customerName" className="block text-sm font-medium text-gray-700">Customer name</label>
                <input id="customerName" value={customerName} onChange={(event) => setCustomerName(event.target.value)}
                  className={inputClass} placeholder="Your full name" autoComplete="name" required minLength={2} maxLength={255} />
              </div>
              <div>
                <label htmlFor="mobileNumber" className="block text-sm font-medium text-gray-700">Mobile number</label>
                <input id="mobileNumber" value={mobileNumber} onChange={(event) => setMobileNumber(event.target.value)}
                  className={inputClass} placeholder="98765 43210" autoComplete="tel" inputMode="tel" required />
                <p className="mt-1 text-xs text-gray-500">This mobile number will be your mobile-app login ID.</p>
              </div>
              {formError && <div className="rounded-md bg-red-50 p-3 text-sm text-red-600">{formError}</div>}
              <button type="submit" disabled={isSubmitting}
                className="w-full rounded-md bg-primary px-4 py-3 font-medium text-white hover:bg-primary-dark disabled:opacity-60">
                {isSubmitting ? 'Submitting...' : 'Register Machine'}
              </button>
            </form>
          )}

          {viewState === 'submitted' && (
            <div className="mt-5 rounded-md bg-green-50 p-4 text-sm text-green-800">
              <div className="mb-1 font-semibold">Registration submitted</div>
              {successMessage || DEFAULT_SUCCESS_MESSAGE}
            </div>
          )}

          {canChangeMachine && (
            <button type="button" onClick={resetMachineEntry}
              className="mt-5 w-full rounded-md border border-gray-300 px-4 py-3 text-sm font-medium text-gray-700 hover:bg-gray-50">
              {viewState === 'submitted' ? 'Register another machine' : 'Use a different Machine ID'}
            </button>
          )}
        </div>

        <p className="mt-5 text-center text-xs text-gray-500">
          Need help? Contact your seller.
        </p>
      </div>
    </main>
  );
}

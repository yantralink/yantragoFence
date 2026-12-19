'use client';

import QRCode from 'qrcode';
import { useEffect, useState } from 'react';

export interface MachineQrMachine {
  machineId: string;
  name: string;
  organizationId: string | null;
}

interface MachineQrDialogProps {
  machine: MachineQrMachine;
  onClose: () => void;
}

function escapeHtml(value: string): string {
  return value
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
}

export default function MachineQrDialog({ machine, onClose }: MachineQrDialogProps) {
  const [qrDataUrl, setQrDataUrl] = useState<string | null>(null);
  const [qrError, setQrError] = useState<string | null>(null);
  const [origin, setOrigin] = useState<string | null>(null);
  const registrationUrl = origin
      ? `${origin}/register-machine/${machine.machineId}`
      : `/register-machine/${machine.machineId}`;
  const canPrint = Boolean(machine.organizationId) && Boolean(qrDataUrl);

  useEffect(() => {
    setOrigin(window.location.origin);
  }, []);

  useEffect(() => {
    if (!origin) return;
    let cancelled = false;
    QRCode.toDataURL(registrationUrl, {
      errorCorrectionLevel: 'M',
      margin: 1,
      width: 512,
    })
        .then((dataUrl) => {
          if (!cancelled) {
            setQrDataUrl(dataUrl);
            setQrError(null);
          }
        })
        .catch(() => {
          if (!cancelled) {
            setQrError('Could not generate the QR code. Close the dialog and try again.');
          }
        });
    return () => {
      cancelled = true;
    };
  }, [origin, registrationUrl]);

  const handlePrint = () => {
    if (!qrDataUrl) return;
    const printWindow = window.open('', '_blank', 'width=420,height=640');
    if (!printWindow) {
      setQrError('The browser blocked the print window. Allow popups for this page and try again.');
      return;
    }

    const machineId = escapeHtml(machine.machineId);
    const url = escapeHtml(registrationUrl);
    printWindow.document.write(`<!doctype html>
<html>
<head>
  <title>YantraGO ${machineId}</title>
  <style>
    @page { margin: 8mm; }
    body { margin: 0; font-family: Arial, sans-serif; }
    .sticker { box-sizing: border-box; width: 90mm; margin: 0 auto; padding: 7mm; border: 1px solid #000; text-align: center; }
    .brand { font-size: 20px; font-weight: 700; margin-bottom: 5mm; }
    img { width: 68mm; height: 68mm; display: block; margin: 0 auto; }
    .machine-id { font-family: monospace; font-size: 24px; font-weight: 700; letter-spacing: 2px; margin-top: 4mm; }
    .url { font-size: 8px; color: #333; overflow-wrap: anywhere; margin-top: 2mm; }
  </style>
</head>
<body>
  <div class="sticker">
    <div class="brand">YantraGO</div>
    <img src="${qrDataUrl}" alt="Machine registration QR" />
    <div class="machine-id">${machineId}</div>
    <div class="url">${url}</div>
  </div>
  <script>
    window.onload = function () { window.focus(); window.print(); };
    window.onafterprint = function () { window.close(); };
  </script>
</body>
</html>`);
    printWindow.document.close();
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4" role="dialog" aria-modal="true">
      <div className="w-full max-w-md rounded-lg bg-white p-6 shadow-xl">
        <div className="mb-4 flex items-start justify-between">
          <div>
            <h2 className="text-lg font-semibold text-gray-900">Machine Registration QR</h2>
            <p className="mt-1 text-sm text-gray-500">Scanning this QR opens the public registration page.</p>
          </div>
          <button type="button" onClick={onClose} className="text-gray-400 hover:text-gray-600" aria-label="Close">
            ×
          </button>
        </div>

        {!machine.organizationId && (
          <div className="mb-4 rounded-md bg-amber-50 p-3 text-sm text-amber-800">
            This machine is not assigned to an organization yet. Assign it before printing stickers;
            scans cannot be approved until an organization admin exists.
          </div>
        )}

        {qrError && <div className="mb-4 rounded-md bg-red-50 p-3 text-sm text-red-600">{qrError}</div>}

        <div className="mx-auto flex max-w-xs flex-col items-center rounded-lg border border-gray-300 bg-white p-5 text-center">
          <div className="mb-3 text-xl font-bold tracking-wide text-gray-900">YantraGO</div>
          {qrDataUrl ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={qrDataUrl} alt={`Registration QR for ${machine.machineId}`} className="h-56 w-56" />
          ) : (
            <div className="flex h-56 w-56 items-center justify-center text-sm text-gray-500">Generating QR...</div>
          )}
          <div className="mt-3 font-mono text-2xl font-semibold tracking-wider text-gray-900">{machine.machineId}</div>
          <div className="mt-1 break-all text-xs text-gray-500">{registrationUrl}</div>
        </div>

        <p className="mt-4 text-xs text-gray-500">
          Machine: <span className="font-medium text-gray-700">{machine.name}</span>. The QR contains only the public
          registration link and never the IMEI.
        </p>

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={onClose}
            className="rounded-md border border-gray-300 px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50">
            Close
          </button>
          <button type="button" onClick={handlePrint} disabled={!canPrint}
            title={machine.organizationId ? 'Print QR sticker' : 'Assign the machine to an organization before printing'}
            className="rounded-md bg-primary px-4 py-2 text-sm font-medium text-white hover:bg-primary-dark disabled:cursor-not-allowed disabled:opacity-50">
            Print
          </button>
        </div>
      </div>
    </div>
  );
}

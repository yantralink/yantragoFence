import { MachineInventoryItem } from './machine-inventory-types';

interface MachineTableProps {
  machines: MachineInventoryItem[];
  onRenewPlan: (machine: MachineInventoryItem) => void;
  onShowQr: (machine: MachineInventoryItem) => void;
  onEdit: (machine: MachineInventoryItem) => void;
  onDelete: (machine: MachineInventoryItem) => void;
}

function formatDateOnly(value?: string): string {
  if (!value) return '—';
  return new Intl.DateTimeFormat('en-GB', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
  }).format(new Date(`${value}T00:00:00`));
}

function statusColor(status: string): string {
  switch (status) {
    case 'ACTIVE': return 'text-green-600';
    case 'IN_STOCK': return 'text-blue-600';
    case 'FAULT': return 'text-red-600';
    case 'OFFLINE': return 'text-gray-500';
    default: return 'text-gray-500';
  }
}

export default function MachineTable({
  machines,
  onRenewPlan,
  onShowQr,
  onEdit,
  onDelete,
}: MachineTableProps) {
  return (
    <div className="overflow-x-auto">
      <table className="min-w-full divide-y divide-gray-200">
        <thead>
          <tr>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Machine ID</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Name</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">IMEI</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Organization</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Customer</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">SIM Expire</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Status</th>
            <th className="px-4 py-2 text-left text-xs font-medium uppercase text-gray-500">Actions</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-gray-200">
          {machines.map((machine) => (
            <tr key={machine.id}>
              <td className="px-4 py-2 font-mono text-sm text-gray-900">{machine.machineId}</td>
              <td className="px-4 py-2 text-sm text-gray-900">{machine.name}</td>
              <td className="px-4 py-2 text-sm text-gray-500">{machine.imei || '—'}</td>
              <td className="px-4 py-2 text-sm text-gray-500">
                {machine.organizationName || (machine.organizationId ? 'Assigned' : 'Unassigned')}
              </td>
              <td className="px-4 py-2 text-sm text-gray-500">{machine.customerName || '—'}</td>
              <td className="px-4 py-2 text-sm text-gray-900">{formatDateOnly(machine.simExpiryDate)}</td>
              <td className={`px-4 py-2 text-sm ${statusColor(machine.status)}`}>{machine.status}</td>
              <td className="px-4 py-2 text-sm">
                <div className="flex gap-2">
                  {machine.simExpiryDate && (
                    <button onClick={() => onRenewPlan(machine)} className="text-primary hover:text-primary-dark">
                      Renew Plan
                    </button>
                  )}
                  <button onClick={() => onShowQr(machine)} className="text-primary hover:text-primary-dark">
                    QR
                  </button>
                  <button onClick={() => onEdit(machine)} className="text-blue-600 hover:text-blue-800">Edit</button>
                  <button onClick={() => onDelete(machine)} className="text-red-600 hover:text-red-800">Delete</button>
                </div>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

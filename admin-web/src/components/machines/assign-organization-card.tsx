'use client';

import { useState } from 'react';
import { Card } from '@/components/ui/card';
import { MachineInventoryItem } from './machine-inventory-types';

interface OrganizationOption {
  id: string;
  name: string;
}

interface AssignOrganizationCardProps {
  machines: MachineInventoryItem[] | undefined;
  organizations: OrganizationOption[] | undefined;
  isPending: boolean;
  onAssign: (machineId: string, organizationId: string) => void;
}

export default function AssignOrganizationCard({
  machines,
  organizations,
  isPending,
  onAssign,
}: AssignOrganizationCardProps) {
  const [selectedOrganizationId, setSelectedOrganizationId] = useState('');
  const [selectedMachineId, setSelectedMachineId] = useState('');

  const handleAssign = () => {
    if (!selectedMachineId || !selectedOrganizationId) return;
    onAssign(selectedMachineId, selectedOrganizationId);
    setSelectedMachineId('');
  };

  return (
    <Card title="Assign Machine to Organization">
      <div className="flex items-end gap-2">
        <div className="flex-1">
          <label className="block text-sm font-medium text-gray-700">Select Organization</label>
          <select value={selectedOrganizationId} onChange={(event) => setSelectedOrganizationId(event.target.value)}
            className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none">
            <option value="">Select organization...</option>
            {organizations?.map((organization) => (
              <option key={organization.id} value={organization.id}>{organization.name}</option>
            ))}
          </select>
        </div>
        <div className="flex-1">
          <label className="block text-sm font-medium text-gray-700">Select Machine</label>
          <select value={selectedMachineId} onChange={(event) => setSelectedMachineId(event.target.value)}
            className="mt-1 block w-full rounded-md border border-gray-300 px-3 py-2 text-sm focus:border-primary focus:outline-none">
            <option value="">Select machine...</option>
            {machines?.filter((machine) => !machine.organizationId).map((machine) => (
              <option key={machine.id} value={machine.id}>{machine.machineId} — {machine.name}</option>
            ))}
          </select>
        </div>
        <button
          onClick={handleAssign}
          disabled={!selectedMachineId || !selectedOrganizationId || isPending}
          className="rounded-md bg-primary px-4 py-2 text-sm font-medium text-white hover:bg-primary-dark disabled:opacity-50"
        >
          Assign
        </button>
      </div>
      <p className="mt-2 text-xs text-gray-500">Only unassigned machines (no organization) are shown in the dropdown.</p>
    </Card>
  );
}

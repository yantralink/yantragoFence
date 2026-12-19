import type { Metadata } from 'next';
import MachineRegistrationClient from './registration-client';

export const metadata: Metadata = {
  title: 'Register Machine — YantraGO',
  description: 'Register your YantraGO fencing machine for activation.',
};

interface RegisterMachinePageProps {
  params: {
    machineId?: string[];
  };
}

export default function RegisterMachinePage({ params }: RegisterMachinePageProps) {
  const initialMachineId = params.machineId?.[0] || null;
  return <MachineRegistrationClient initialMachineId={initialMachineId} />;
}

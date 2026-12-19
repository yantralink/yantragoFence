'use client';

interface RegistrationRequestPaginationProps {
  page: number;
  totalPages: number;
  onPageChange: (page: number) => void;
}

export default function RegistrationRequestPagination({
  page,
  totalPages,
  onPageChange,
}: RegistrationRequestPaginationProps) {
  if (totalPages <= 1) return null;

  return (
    <div className="mt-4 flex items-center justify-between">
      <span className="text-sm text-gray-500">Page {page + 1} of {totalPages}</span>
      <div className="flex gap-2">
        <button type="button" onClick={() => onPageChange(Math.max(0, page - 1))} disabled={page === 0}
          className="rounded-md border border-gray-300 px-3 py-1 text-sm disabled:opacity-50">
          Previous
        </button>
        <button type="button" onClick={() => onPageChange(Math.min(totalPages - 1, page + 1))} disabled={page >= totalPages - 1}
          className="rounded-md border border-gray-300 px-3 py-1 text-sm disabled:opacity-50">
          Next
        </button>
      </div>
    </div>
  );
}

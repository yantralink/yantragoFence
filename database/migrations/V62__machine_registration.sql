-- V62__machine_registration.sql
-- Public QR/manual machine registration requests. A request is only a
-- PENDING onboarding intent; approval in a later phase creates/reuses the
-- customer and assigns the machine through the existing services.

CREATE TABLE machine_registration_requests (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id   UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    machine_id        UUID NOT NULL REFERENCES machines(id) ON DELETE CASCADE,
    customer_name     VARCHAR(255) NOT NULL,
    mobile_number     VARCHAR(10) NOT NULL,
    status            VARCHAR(20) NOT NULL,
    customer_id       UUID REFERENCES customers(id) ON DELETE CASCADE,
    reviewed_by       UUID,
    reviewed_at       TIMESTAMPTZ,
    rejection_reason  VARCHAR(500),
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_machine_registration_requests_status
        CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED'))
);

COMMENT ON TABLE machine_registration_requests IS 'Customer onboarding requests submitted by scanning a machine QR code or entering its public Machine ID.';
COMMENT ON COLUMN machine_registration_requests.organization_id IS 'Copied from the machine at submission; used for tenant isolation of the approval queue.';
COMMENT ON COLUMN machine_registration_requests.mobile_number IS 'Normalized 10-digit Indian mobile number; also becomes the login ID when a new customer is approved.';
COMMENT ON COLUMN machine_registration_requests.customer_id IS 'Customer created or reused when the request is approved.';
COMMENT ON COLUMN machine_registration_requests.reviewed_by IS 'Admin user who approved or rejected the request.';

CREATE INDEX idx_machine_registration_requests_org_status_created
    ON machine_registration_requests (organization_id, status, created_at DESC);

-- A machine can have only one open registration request. The partial unique
-- index is also the database race guard for simultaneous public submissions.
CREATE UNIQUE INDEX machine_registration_requests_one_pending_per_machine
    ON machine_registration_requests (machine_id)
    WHERE status = 'PENDING';

-- The five-pending-per-mobile cap is checked on every public submission.
-- Keep that lookup bounded to the small pending subset instead of scanning
-- the approval history as the table grows.
CREATE INDEX idx_machine_registration_requests_pending_mobile
    ON machine_registration_requests (mobile_number)
    WHERE status = 'PENDING';

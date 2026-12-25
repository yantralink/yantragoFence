-- PostgreSQL needs a unique target for the tenant-bound foreign key.
CREATE UNIQUE INDEX uq_users_id_organization ON users (id, organization_id);

CREATE TABLE password_reset_challenges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID,
    organization_id UUID REFERENCES organizations(id) ON DELETE CASCADE,
    phone_hash VARCHAR(64) NOT NULL,
    credential_binding VARCHAR(64),
    otp_hash VARCHAR(64) NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    failed_attempts INT NOT NULL DEFAULT 0 CHECK (failed_attempts BETWEEN 0 AND 3),
    verified_at TIMESTAMPTZ,
    reset_token_hash VARCHAR(64),
    reset_token_expires_at TIMESTAMPTZ,
    consumed_at TIMESTAMPTZ,
    invalidated_at TIMESTAMPTZ,
    request_ip VARCHAR(45),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_prc_user_organization FOREIGN KEY (user_id, organization_id)
        REFERENCES users (id, organization_id) MATCH FULL ON DELETE CASCADE,
    -- A decoy participates in phone limits but cannot be verified.
    CHECK ((user_id IS NULL AND organization_id IS NULL AND credential_binding IS NULL AND verified_at IS NULL)
        OR (user_id IS NOT NULL AND organization_id IS NOT NULL AND credential_binding IS NOT NULL)),
    CHECK ((verified_at IS NULL AND reset_token_hash IS NULL AND reset_token_expires_at IS NULL)
        OR (verified_at IS NOT NULL AND reset_token_hash IS NOT NULL AND reset_token_expires_at IS NOT NULL)),
    CHECK (consumed_at IS NULL OR verified_at IS NOT NULL)
);

CREATE INDEX idx_prc_phone_created ON password_reset_challenges (phone_hash, created_at DESC);
CREATE INDEX idx_prc_created_at ON password_reset_challenges (created_at);
CREATE INDEX idx_prc_user ON password_reset_challenges (user_id);
CREATE UNIQUE INDEX uq_prc_reset_token_hash ON password_reset_challenges (reset_token_hash)
    WHERE reset_token_hash IS NOT NULL;

CREATE INDEX idx_users_phone_normalized
    ON users (right(regexp_replace(phone, '[^0-9]', '', 'g'), 10))
    WHERE phone IS NOT NULL;

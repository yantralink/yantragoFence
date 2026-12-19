-- Phase 5: first-login password setup.
-- Existing users are explicitly unaffected: the column defaults to FALSE.
ALTER TABLE users
    ADD COLUMN IF NOT EXISTS must_change_password BOOLEAN NOT NULL DEFAULT FALSE;

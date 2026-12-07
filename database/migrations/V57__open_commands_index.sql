-- Phase 1: partial index for the command timeout sweep.
-- The scheduler queries open commands by created_at every 10 seconds;
-- the partial index keeps that cheap even as machine_commands grows.
CREATE INDEX IF NOT EXISTS idx_machine_commands_open ON machine_commands(created_at)
    WHERE status IN ('PENDING', 'QUEUED', 'SENT', 'ACK');

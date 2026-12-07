-- Phase 2: at most one open command per machine, guaranteed by the database.
-- A Java-side check alone cannot stop two requests arriving in the same
-- millisecond; the partial unique index can.
--
-- The guard fails loudly if duplicates still exist — the Phase 1 backfill
-- (V58) must have closed the old stuck commands first. Deploying this while
-- a machine has two open commands aborts the migration instead of silently
-- picking one.

DO $$
DECLARE
    offender RECORD;
BEGIN
    SELECT machine_id, COUNT(*) AS open_count
    INTO offender
    FROM machine_commands
    WHERE status IN ('PENDING', 'QUEUED', 'SENT', 'ACK')
    GROUP BY machine_id
    HAVING COUNT(*) > 1
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'machine % still has % open commands — run the V58 timeout backfill first',
            offender.machine_id, offender.open_count;
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_machine_commands_one_open
    ON machine_commands(machine_id)
    WHERE status IN ('PENDING', 'QUEUED', 'SENT', 'ACK');

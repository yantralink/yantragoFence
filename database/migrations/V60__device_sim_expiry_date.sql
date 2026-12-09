-- V60__device_sim_expiry_date.sql
-- Current effective SIM expiry date for each device.
-- recharges remains the audit/history table; this column is the current-state value
-- used by machine APIs and expiry detection.

ALTER TABLE devices
    ADD COLUMN IF NOT EXISTS sim_expiry_date DATE;

COMMENT ON COLUMN devices.sim_expiry_date IS 'Current effective SIM expiry date (customer-facing calendar date). Initial value is first assignment date + 1 year; renewals may advance but never reduce it.';

-- Backfill initial complimentary validity from the earliest machine assignment.
-- machine_assignments.assigned_at is TIMESTAMPTZ; convert to the product-facing
-- Asia/Kolkata calendar date before adding one calendar year.
WITH first_assignment AS (
    SELECT machine_id, MIN(assigned_at) AS first_assigned_at
    FROM machine_assignments
    GROUP BY machine_id
)
UPDATE devices d
SET sim_expiry_date = initial_expiry.expiry_date
FROM (
    SELECT m.id AS machine_id,
           COALESCE(
               ((fa.first_assigned_at AT TIME ZONE 'Asia/Kolkata')::date + INTERVAL '1 year')::date,
               ((c.created_at AT TIME ZONE 'Asia/Kolkata')::date + INTERVAL '1 year')::date
           ) AS expiry_date
    FROM machines m
    LEFT JOIN first_assignment fa ON fa.machine_id = m.id
    LEFT JOIN customers c ON c.id = m.customer_id
) initial_expiry
WHERE d.machine_id = initial_expiry.machine_id
  AND d.sim_expiry_date IS NULL
  AND initial_expiry.expiry_date IS NOT NULL;

-- Backfill renewal validity. A recharge can advance the expiry date but must
-- never move it backward from the initial complimentary validity.
WITH max_recharge AS (
    SELECT device_id,
           MAX((valid_until AT TIME ZONE 'Asia/Kolkata')::date) AS expiry_date
    FROM recharges
    WHERE valid_until IS NOT NULL
    GROUP BY device_id
)
UPDATE devices d
SET sim_expiry_date = max_recharge.expiry_date
FROM max_recharge
WHERE d.id = max_recharge.device_id
  AND (d.sim_expiry_date IS NULL OR max_recharge.expiry_date > d.sim_expiry_date);

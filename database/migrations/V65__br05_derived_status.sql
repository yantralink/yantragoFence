-- Separate from V64's hardware input edges. Existing raw values have no
-- trustworthy battery/voltage timestamps until their next observation.
ALTER TABLE devices
    ADD COLUMN battery_observed_at timestamptz,
    ADD COLUMN voltage_observed_at timestamptz,
    ADD COLUMN charging_observed_at timestamptz,
    ADD COLUMN gsm_observed_at timestamptz,
    ADD COLUMN relay_observed_at timestamptz,
    ADD COLUMN status_bound_at timestamptz,
    ADD COLUMN status_fault varchar(7) NOT NULL DEFAULT 'UNKNOWN'
        CHECK (status_fault IN ('ON','OFF','UNKNOWN')),
    ADD COLUMN status_charging varchar(7) NOT NULL DEFAULT 'UNKNOWN'
        CHECK (status_charging IN ('ON','OFF','UNKNOWN')),
    ADD COLUMN status_last_fault boolean,
    ADD COLUMN status_pending_reconcile boolean NOT NULL DEFAULT false,
    ADD COLUMN status_server_owned boolean NOT NULL DEFAULT false,
    ADD COLUMN status_rules_version bigint NOT NULL DEFAULT 0,
    ADD COLUMN status_revision bigint NOT NULL DEFAULT 0,
    ADD COLUMN status_evaluated_at timestamptz,
    ADD COLUMN status_next_expiry timestamptz;

CREATE INDEX idx_devices_status_expiry ON devices(status_next_expiry, id)
    WHERE status_next_expiry IS NOT NULL;
CREATE INDEX idx_devices_status_version ON devices(status_rules_version, id)
    WHERE status_evaluated_at IS NOT NULL;
CREATE INDEX idx_devices_status_owner ON devices(machine_id) WHERE status_server_owned;

-- Packets generated before this migration cannot safely become the first
-- post-upgrade baseline. Existing raw values remain displayable, but derived
-- freshness starts only with the next observation after this boundary.
UPDATE devices SET status_bound_at = clock_timestamp() WHERE machine_id IS NOT NULL;

CREATE FUNCTION initialize_br05_binding() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.machine_id IS NOT NULL AND NEW.status_bound_at IS NULL THEN
        NEW.status_bound_at := clock_timestamp();
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER initialize_br05_binding_before_insert
BEFORE INSERT ON devices FOR EACH ROW
EXECUTE FUNCTION initialize_br05_binding();

-- A reassignment may happen without an intervening telemetry packet.
CREATE FUNCTION reset_br05_binding() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    -- End the old binding's episode without publishing a resolution or
    -- disturbing an incident monitored by another device on that machine.
    IF OLD.machine_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM devices other WHERE other.machine_id = OLD.machine_id
        AND other.organization_id = OLD.organization_id AND other.id <> OLD.id
    ) THEN
        UPDATE alerts SET incident_state = 'RESOLVED', resolved_at = clock_timestamp(),
            updated_at = clock_timestamp(), message = 'Fence monitoring ended: device reassigned'
        WHERE organization_id = OLD.organization_id AND machine_id = OLD.machine_id
          AND (device_id IS NULL OR device_id = OLD.id)
          AND alert_type = 'FENCE_FAULT' AND incident_state = 'OPEN';
    END IF;
    NEW.status_bound_at := clock_timestamp();
    NEW.battery_pct := NULL;
    NEW.voltage := NULL;
    NEW.ignition_on := NULL;
    NEW.charging := NULL;
    NEW.gsm_signal := NULL;
    NEW.last_telemetry_at := NULL;
    NEW.charging_observed_at := NULL;
    NEW.gsm_observed_at := NULL;
    NEW.relay_observed_at := NULL;
    NEW.battery_observed_at := NULL;
    NEW.voltage_observed_at := NULL;
    NEW.ignition_updated_at := NULL;
    NEW.status_fault := 'UNKNOWN';
    NEW.status_charging := 'UNKNOWN';
    NEW.status_last_fault := NULL;
    NEW.status_pending_reconcile := false;
    NEW.status_server_owned := false;
    NEW.status_rules_version := 0;
    NEW.status_revision := OLD.status_revision + 1;
    NEW.status_evaluated_at := NULL;
    NEW.status_next_expiry := NULL;
    RETURN NEW;
END;
$$;

CREATE TRIGGER reset_br05_binding_before_update
BEFORE UPDATE OF organization_id, machine_id ON devices FOR EACH ROW
WHEN (OLD.organization_id IS DISTINCT FROM NEW.organization_id
   OR OLD.machine_id IS DISTINCT FROM NEW.machine_id)
EXECUTE FUNCTION reset_br05_binding();

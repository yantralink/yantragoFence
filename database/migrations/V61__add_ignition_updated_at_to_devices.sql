-- Freshness timestamp for the ACC (ignition) state on the devices table.
-- Set by TelemetryConsumer whenever a message carries a non-null ignitionOn,
-- using the device-side measurement time (same clock domain as
-- last_telemetry_at). NULL = the device has never reported ACC.
-- The mobile app treats ACC older than the freshness window as unknown,
-- so a dead/offline device cannot display a stale ON/OFF forever.
-- Same type as last_telemetry_at (V33): TIMESTAMPTZ. Additive, no backfill.
ALTER TABLE devices ADD COLUMN ignition_updated_at TIMESTAMPTZ;

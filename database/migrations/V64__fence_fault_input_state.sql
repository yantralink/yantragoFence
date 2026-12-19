-- V64__fence_fault_input_state.sql
-- Input-driven machine state (design: docs/FENCE_FAULT_AC_INPUT_DESIGN.md).
--
-- Replaces the battery-percentage state encoding with proper hardware inputs:
--   AC detection input (alarm codes 0x4C/0x4D)  -> input_charging_state
--   SOS input pulse stream (alarm code 0x01)    -> fence_fault_active
--
-- device_states gains the denormalized bulb-state flags so REST/WebSocket
-- paths read them without touching Redis. device_alarm_events is the audit
-- log of input events — state boundaries only, never individual pulses.

ALTER TABLE device_states
    ADD COLUMN IF NOT EXISTS input_charging_state      VARCHAR(8) NOT NULL DEFAULT 'UNKNOWN',
    ADD COLUMN IF NOT EXISTS input_charging_updated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS fence_fault_active        BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS fence_fault_since         TIMESTAMPTZ;

COMMENT ON COLUMN device_states.input_charging_state IS
    'ON | OFF | UNKNOWN — last AC-input edge (alarm 0x4C = ON, 0x4D = OFF). UNKNOWN until the first edge.';
COMMENT ON COLUMN device_states.input_charging_updated_at IS
    'Server time of the last state-changing AC edge.';
COMMENT ON COLUMN device_states.fence_fault_active IS
    'True while an SOS pulse-stream episode is active (pulses every ~5 s; cleared after 35 s of silence).';
COMMENT ON COLUMN device_states.fence_fault_since IS
    'Episode start (first pulse) of the currently active fault. NULL when no fault active.';

CREATE TABLE IF NOT EXISTS device_alarm_events (
    id              UUID PRIMARY KEY,
    organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    device_id       UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    machine_id      UUID REFERENCES machines(id) ON DELETE SET NULL,
    imei            VARCHAR(20) NOT NULL,
    alarm_code      INTEGER NOT NULL,
    event_meaning   VARCHAR(40) NOT NULL,
    occurred_at     TIMESTAMPTZ NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE device_alarm_events IS
    'Audit log of input alarm events — state boundaries only (episode start/end, AC edges). Never individual pulses.';
COMMENT ON COLUMN device_alarm_events.event_meaning IS
    'FAULT_EPISODE_START | FAULT_EPISODE_END | CHARGING_ON | CHARGING_OFF | UNMAPPED_ALARM';
COMMENT ON COLUMN device_alarm_events.occurred_at IS
    'Server receipt time (gateway/clock domain of the backend).';

CREATE INDEX IF NOT EXISTS idx_device_alarm_events_machine_time
    ON device_alarm_events (machine_id, occurred_at);

CREATE INDEX IF NOT EXISTS idx_device_alarm_events_device_time
    ON device_alarm_events (device_id, occurred_at);

# Fence Fault & Charging Status — SOS/AC Input-Based Design

**Status:** Draft — awaiting approval before implementation
**Date:** 2026-12-19
**Replaces:** battery-percentage encoding logic (`BatteryStateAlertService` + mobile battery-level bulb derivation)

---

## 1. Background

### 1.1 Current implementation (being replaced)

Machine states are currently encoded in the device's **internal battery percentage** channel:

| Battery % | Meaning |
|---|---|
| 0, 20, 40 | Fence fault (red bulb) |
| 0, 60 | Charging (green bulb) |
| other | Normal |

This is implemented in:
- Backend: `BatteryStateAlertService` — raises/resolves `FENCE_FAULT` incidents on transitions
- Mobile: `detail_info_grid.dart` — `kFenceFaultBatteryLevels` / `kChargingBatteryLevels` drive the bulbs

**Why it must be replaced:** the production device (IMEI `866221071626621`, machine `YG000013`) now reports **real battery percentages** (100%, 80%, …). As the internal battery drains through 40% / 20% / 0%, the old logic would raise **false fence faults**. The encoding channel no longer exists on this hardware.

### 1.2 New hardware inputs — verified on production, 19 Dec 2026

Live bench tests against the production gateway established the exact behavior of both inputs:

#### AC detection input (white/blue wire) — state input, both edges

| Event | Alarm code | Meaning |
|---|---|---|
| Input goes active | `0x4C` | AC ON |
| Input goes inactive | `0x4D` | AC OFF |

- Both edges reported within ~1 second of the physical transition.
- Verified sequence: `12:30:35 ON → 12:31:46 OFF → 12:31:46 ON → 12:31:47 OFF`.
- **This is a true state input: the current state is always derivable from the last edge.**

#### SOS input — pulse stream while fault active

Controlled tests:

| Test | Result |
|---|---|
| Hold button 2 min 20 s continuously | Exactly **one** `0x01` at press start; nothing during hold; nothing at release |
| Press-release cycling (~4–6 s hold, ~2 s release) | **One `0x01` per press**, no merging, no cooldown — presses 7 s apart each fired |
| Machine fault line wired to SOS input (observed 15:15–15:17 IST) | **Continuous `0x01` pulses every ~4–5 seconds for as long as the fault line is active** |

**Key insight:** the fencing machine's fault output re-triggers the SOS input repeatedly while the fault is present. In real deployment the SOS input behaves as a **pulse stream**: ~one alarm every 4–5 seconds while the fault exists, silence when the fault clears.

Therefore:

```text
fault active  ⟺  pulses arriving every ~5 s
fault clear   ⟺  pulse stream stops
```

There is no OFF edge — clearance must be inferred from a **pulse timeout**.

---

## 2. Requirements (from product owner)

1. **Charging status** is driven by the AC input: `0x4C` = charging ON, `0x4D` = charging OFF. The green bulb follows this state.
2. **Fence fault** is driven by the SOS pulse stream:
   - Pulses arriving every ~5–10 s → red bulb ON continuously (no flicker).
   - No pulse for 30–40 s → fault cleared, red bulb OFF.
3. **Notification** "fence fault detected" fires **once per fault episode** — on the first pulse only.
4. Repeated pulses during an active episode must **not** re-trigger notifications.
5. Replace the battery-percentage encoding logic entirely.

---

## 3. Design overview

### 3.1 No gateway changes required

The gateway already publishes every alarm code (`0x01`, `0x4C`, `0x4D` included) as `DeviceEventMessage` type `ALARM` on RabbitMQ — verified in production logs (`Published alarm event: ... code=0x4C`). The backend `DeviceEventConsumer` simply doesn't map them yet. **All work is backend + mobile.**

### 3.2 Two independent state machines

```text
┌─────────────────────────────────────────────────────────────┐
│ AC INPUT → CHARGING STATE (edge-pair machine)               │
│                                                             │
│   0x4C ──► CHARGING_ON                                      │
│   0x4D ──► CHARGING_OFF                                     │
│                                                             │
│   State persists in DB. Bulb = current persisted state.     │
└─────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────┐
│ SOS INPUT → FENCE FAULT STATE (pulse-timeout machine)       │
│                                                             │
│            first pulse                                      │
│   HEALTHY ───────────► FAULT_ACTIVE                         │
│     ▲                    │  │                               │
│     │                    │  └─ each pulse refreshes         │
│     │                    │     lastPulseAt (silent)         │
│     │                    │                                 │
│     └────────────────────┴─ no pulse for T_CLEAR            │
│          (sweeper, silent resolution)                       │
│                                                             │
│   T_CLEAR = 35 s (configurable, range 30–40 s)              │
└─────────────────────────────────────────────────────────────┘
```

---

## 4. Backend design

### 4.1 New service: `MachineInputStateService`

Single service owning both input-driven state machines. Invoked **only** from `DeviceEventConsumer` (RabbitMQ path — per AGENTS.md rule 4).

**Responsibilities:**

| Input | Action |
|---|---|
| `0x4C` | Persist charging state ON; resolve nothing; no notification (charging has no notification per existing product decision) |
| `0x4D` | Persist charging state OFF; no notification |
| `0x01` (SOS) | Fence-fault pulse handling — see below |

**SOS pulse handling — the scale rule: high-frequency work in Redis, never in Postgres:**

```text
onPulse(machineId, orgId, timestamp):
    // ONE Redis write per pulse — the ONLY per-pulse work.
    // Value holds both last-pulse timestamp and running pulse count.
    redis.set("fence:pulse:{machineId}", "{timestamp}:{count+1}", TTL=120s)

    if no open FENCE_FAULT incident:
        canonicalAlertService.processAlertEvent(
            machineId, "FENCE_FAULT", "WARNING",
            "Fence fault detected", timestamp, ...)
        // creates incident + outbox OPEN event → exactly one notification
        // this is the ONLY Postgres write of the episode opening
    // else: NOTHING further. No DB write per pulse, ever.
```

The pulse count accumulates in Redis (read-modify-write of the same key).
At episode close the sweeper transfers the final count to the incident row —
one DB write per episode instead of ~21,600 per episode-day.

### 4.2 Required addition to `CanonicalAlertService`: `finalizeIncidentSilently`

**Critical finding:** `processAlertEvent` writes an outbox event on **every** call — including occurrence updates of already-open incidents (state `"OPEN"` either way). Even setting that aside, writing to Postgres per pulse would mean ~32M wasted UPDATEs/day in a 1500-machine fault wave.

A new method is required — used **once per episode, at close time**, by the sweeper:

```java
/**
 * Writes the final occurrenceCount and lastObservedAt of an open incident
 * WITHOUT an outbox event, then resolves it silently. Used by the fence-fault
 * sweeper to close pulse-timeout episodes with accurate diagnostics.
 */
@Transactional
public void finalizeIncidentSilently(UUID orgId, UUID machineId,
                                     String alertType, int finalOccurrenceCount,
                                     Instant lastObservedAt, String resolutionMessage)
```

- Pure SQL `UPDATE` on the open incident row (occurrence count, last observed, resolved state).
- No outbox write, no inbox item, no push.
- `occurrenceCount` ≈ pulses per episode ≈ fault duration × pulses-per-second — a useful diagnostic preserved without per-pulse cost.
- If Redis pulse data was lost (flush/failover), the incident still resolves with whatever count it had — resolution correctness never depends on Redis.

### 4.3 Timeout sweeper: `FenceFaultTimeoutSweeper`

A `@Scheduled` job (fixed delay **10 s**) that:

```text
for each open FENCE_FAULT incident:
    pulseData = redis.get("fence:pulse:{machineId}")
    lastPulse, count = parse(pulseData)
    if pulseData missing OR now - lastPulse > T_CLEAR (35 s):
        canonicalAlertService.finalizeIncidentSilently(
            orgId, machineId, "FENCE_FAULT", count, lastPulse,
            "No fault pulse for 35 s — cleared")
        set device_states.fence_fault_active = false
        broadcast fault-cleared to /topic/telemetry/{machineId}
        redis.delete("fence:pulse:{machineId}")
```

Resolution is **silent** (no resolution notification) — consistent with the existing design where only fault detection is user-facing.

The sweeper iterates **open fault incidents only** — a tiny set even in the worst case (number of simultaneously faulting machines, never the whole fleet). One Redis GET per open incident per sweep.

**Why Redis:** already in the stack (Redis 7), fast key lookups, natural TTL expiry, survives backend restart. The incident row in Postgres remains the durable record; Redis is only the liveness clock.

### 4.4 DeviceEventConsumer changes

Extend alarm routing — **no change to existing mappings**:

```java
private static final int ALARM_SOS        = 0x01;  // fence-fault pulse
private static final int ALARM_AC_ON      = 0x4C;  // charging on
private static final int ALARM_AC_OFF     = 0x4D;  // charging off

// in handleAlarmCode, before ALARM_CODE_MAP lookup:
if (alarmCode == ALARM_SOS || alarmCode == ALARM_AC_ON || alarmCode == ALARM_AC_OFF) {
    machineInputStateService.handleInputAlarm(alarmCode, deviceInfo, message);
    return;
}
```

### 4.5 State persistence for bulb rendering

New columns on `device_states` (the fast-lookup table already used for relay state):

| Column | Type | Meaning |
|---|---|---|
| `input_charging_state` | `VARCHAR(8)` | `ON` / `OFF` / `UNKNOWN` — last AC edge |
| `input_charging_updated_at` | `TIMESTAMP` | when the last AC edge arrived |
| `fence_fault_active` | `BOOLEAN` | maintained by pulse handler + sweeper |
| `fence_fault_since` | `TIMESTAMP` | episode start (first pulse) |

Flyway migration per AGENTS.md rule 14.

`fence_fault_active` is updated in exactly two places:
- Pulse handler: set `true` on first pulse of an episode.
- Sweeper: set `false` on timeout.

This denormalized flag lets REST/WebSocket paths read state **without touching Redis**.

### 4.6 State exposure to the app

**WebSocket (live):** `TelemetryBroadcastService.broadcastTelemetry` currently sends voltage/battery/gsm/charging/ignition. Extend the payload:

```json
{
  "...existing fields...": "...",
  "inputChargingState": "ON",
  "fenceFaultActive": true
}
```

The broadcast must be emitted:
- With regular telemetry frames (read current flags from `device_states`).
- **Immediately** on fault open/clear and AC edges — don't wait for the next heartbeat; bulbs must respond within seconds. A dedicated lightweight broadcast from `MachineInputStateService`/sweeper after each state change.

**REST (snapshot):** extend `TelemetryLatestDto` (or machine detail response) with the same two fields, sourced from `device_states`.

### 4.7 Retirement of `BatteryStateAlertService`

- Remove the `batteryStateAlertService.evaluate(...)` call from `TelemetryConsumer`.
- Remove the service class itself (dead code after removal — per standards, delete, don't comment out).
- Mobile: delete `fenceFaultState()` / `chargingState()` battery-encoding derivation and the `kFenceFaultBatteryLevels` / `kChargingBatteryLevels` constants.
- **Existing open incidents:** migration-time cleanup — resolve any open `FENCE_FAULT` incidents silently so stale episodes don't linger (one-line SQL in the release runbook, not a Flyway data migration).

**Coexistence question — decision needed:** if some field devices still use battery encoding, make the new logic **per-protocol or per-device-model** rather than global. Since production fleet is the 7-wire machine on CONCOX_V5/BR05, global replacement is proposed. Confirm before Phase 1.

### 4.8 Configuration

```yaml
fence-fault:
  pulse-clear-timeout-seconds: 35   # no-pulse window that clears the fault (spec: 30–40)
  sweeper-interval-ms: 10000
  pulse-key-ttl-seconds: 120        # comfortably exceeds T_CLEAR; key always outlives the episode
```

### 4.8A Raw alarm event log: `device_alarm_events` (confirmed — decision 6)

Complete auditable history of input events — boundaries only, never pulses:

```sql
CREATE TABLE device_alarm_events (
    id              UUID PRIMARY KEY,
    organization_id UUID NOT NULL REFERENCES organizations(id),
    device_id       UUID NOT NULL REFERENCES devices(id),
    machine_id      UUID REFERENCES machines(id),
    imei            VARCHAR(20) NOT NULL,
    alarm_code      INTEGER NOT NULL,        -- raw protocol code: 0x01, 0x4C, 0x4D, ...
    event_meaning   VARCHAR(40) NOT NULL,    -- FAULT_EPISODE_START | FAULT_EPISODE_END |
                                             -- CHARGING_ON | CHARGING_OFF | UNMAPPED_ALARM
    occurred_at     TIMESTAMPTZ NOT NULL,    -- server receipt time
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- index on (machine_id, occurred_at) for per-machine history queries
```

**Write points — low volume by construction:**

| When | Row written |
|---|---|
| First SOS pulse of an episode | `FAULT_EPISODE_START` |
| Sweeper closes episode | `FAULT_EPISODE_END` |
| `0x4C` arrives | `CHARGING_ON` |
| `0x4D` arrives | `CHARGING_OFF` |
| Any other unmapped alarm code | `UNMAPPED_ALARM` (cheap, rare — keeps diagnostic visibility of e.g. vibration storms) |
| Individual repeat pulses | **NEVER** — this is the 32M-rows/day trap |

Estimated volume: a few rows per machine per day worst case. No partitioning needed.

### 4.9 Logging discipline (required at scale)

Today the gateway and backend log **every** event at INFO/DEBUG. In a mass-fault wave:

```text
1500 machines × 1 pulse/4 s = ~375 pulses/sec = ~32M log lines/day ≈ 6–10 GB/day
```

That volume is the single genuine scaling risk — not CPU, not DB. Mandatory rules:

- **Per-pulse logging at DEBUG/TRACE only** — no INFO line per pulse in `MachineInputStateService`.
- **Episode transitions logged at INFO** — open and close only (2 lines per episode).
- Gateway already logs each alarm publication at INFO (`Published alarm event`) — demote to DEBUG for `0x01` specifically, or accept and monitor journald rotation. Decision at implementation time; measure first.
- Optionally: one sampled INFO line per N pulses (e.g. every 100th) as a liveness breadcrumb.

---

## 5. Mobile design

`detail_info_grid.dart` changes:

| Card | Before | After |
|---|---|---|
| Charging status bulb | Derived from battery % ∈ {0, 60} | Driven by `inputChargingState` (`ON` = green lit, `OFF` = grey, null = no report) |
| Fence fault bulb | Derived from battery % ∈ {0, 20, 40} | Driven by `fenceFaultActive` (true = red lit) |

- Both fields flow through the existing REST + live-socket merge (`effective_telemetry.dart`, `telemetry_socket_provider.dart`) — extend those models with the two nullable fields, same freshness rules as other live fields.
- Everything else on the card grid is untouched: battery % still comes from voltage mapping, machine status from ACC.
- **Verified isolation:** the battery-encoding derivation exists only in `detail_info_grid.dart` — the machine list, analytics fault timeline, and notification preferences do not use it (analytics reads the `alerts` table, unaffected). Mobile scope is confined to this one widget tree plus the telemetry models/providers.
- Old app versions simply ignore the two new payload fields — backward compatible rollout; no forced upgrade.
- Update `Machine`/telemetry models `fromJson`, widget tests, and goldens per repo verification rules.

---

## 6. Edge cases & decisions

| Case | Behavior |
|---|---|
| **Device offline** (no connectivity) | Pulses stop → sweeper clears fault after 35 s even if the physical fault persists. Accepted: device state separately shows offline; a fault we cannot hear about is indistinguishable from no fault. Documented limitation. |
| **Backend restart** | Redis pulse keys survive; open incidents survive in DB. Sweeper resumes. Worst case: one falsely cleared episode if restart coincides with fault — next pulse re-opens within 5 s and re-notifies. Acceptable. |
| **Gateway restart / reconnect** | Device re-login; pulses resume if fault active. Same self-healing as above. |
| **AC state at first connect** | No edge has ever been seen → `UNKNOWN`, bulb grey with "no report". In practice the device emits an AC edge right after login (observed in production), so this resolves itself in seconds. |
| **SOS pressed manually (button)** | Indistinguishable from machine fault pulses at protocol level. A manual press fires one pulse → fault episode opens → auto-clears 35 s later. Accepted: the SOS button is not part of the installed product UX. |
| **Notification storm** | Impossible by construction: one notification per episode; episode minimum length ~35 s; storm protection (10/min, 5/type/hr) is a backstop. |
| **Pulse jitter** | Observed pulse period ~4–5 s; spec assumption 5–10 s. T_CLEAR 35 s gives ≥ 3 missed pulses before false clearance — robust. |
| **Clock** | Gateway stamps alarm events with `Instant.now()` (server clock) — verified in `ConcoxV5ProtocolHandler.publishAlarmEvent`. Redis timestamps written by backend, compared by sweeper — same clock domain throughout, no device-clock dependency. |
| **LBS alarm packet `0x19`** | Gateway does not parse packet type `0x19` — but per the protocol document this packet "is not available for vehicle-mounted" devices (BR05 is vehicle-mounted), and every production alarm observed so far arrived via `0x26`. Low risk; no action. If a future device model emits `0x19`, a parser addition would be needed (small, isolated change — review per AGENTS.md rule 13). |
| **Concurrent pulses** | RabbitMQ may deliver pulses to parallel consumer threads. Two first-pulses racing to open the incident are protected by the partial unique index `idx_alerts_open_incident` (one open incident per key, verified in V22) — the loser's insert fails and is treated as a repeat pulse. No duplicate incidents, no duplicate notifications (downstream dedup by incident). |
| **Multi-instance backend** | Production runs a single backend instance today. If scaled horizontally later: pulse handling is safe (shared Redis state, unique index), sweeper duplication is harmless (idempotent resolution — second resolver finds no open incident). No design change needed. |
| **Mass-fault wave** (hundreds+ machines faulting for days) | Verified feasible — see Section 7A. Push notifications to a single user are throttled by storm protection in such a wave (by design — inbox items are all preserved). |

---

## 7. Analytics & history

- `FENCE_FAULT` incidents continue to land in the `alerts` table with `firstObservedAt`/`lastObservedAt`/`occurrenceCount` — the analytics fault timeline keeps working unchanged.
- `occurrenceCount` ≈ number of pulses ≈ fault duration × (pulses/sec) — useful diagnostic, written once at episode close by the sweeper.
- Episode duration = `lastObservedAt - firstObservedAt + T_CLEAR` approximately.

---

## 7A. Scale verification (1500-machine stress scenario)

Scenario: **1500 machines faulting continuously for 2–3 days** — far beyond any realistic fleet state.

```text
1500 machines × 1 pulse/4 s = ~375 pulses/sec sustained = ~32M pulses/day
```

| Layer | Load | Verdict |
|---|---|---|
| TCP gateway (Netty) | 375 small packets/sec — same size as heartbeats already processed | ✅ trivial |
| RabbitMQ | 375 msg/sec vs tens of thousands/sec capacity | ✅ trivial |
| Redis | 375 SET/sec + sweeper GETs vs 100k+ ops/sec | ✅ trivial |
| Postgres incident writes | **Zero per pulse** — 1500 opens + 1500 closes across 3 days | ✅ nothing |
| Sweeper | 1500 Redis GETs per 10 s sweep = 150/sec | ✅ trivial |
| WebSocket broadcasts | Transitions only — no per-pulse broadcast | ✅ nothing |
| Notification pipeline | 1500 episode-open notifications total, not per pulse | ✅ fine |
| **Log volume** | **would be 32M lines/day ≈ 6–10 GB/day** | ⚠️ **mitigated by §4.9 logging discipline — mandatory** |

Design invariants that make this hold:

1. **No Postgres write per pulse** — Redis carries all high-frequency state.
2. **No broadcast per pulse** — bulbs need state transitions, not pulses.
3. **No notification per pulse** — incident dedup by construction.
4. **No per-pulse raw event logging** — if the optional `device_alarm_events` table is ever added, it records episode boundaries and AC edges only, never individual pulses (32M rows/day otherwise).

No new technology, no new services, no architectural change (AGENTS.md rule 11 compliant).

---

## 8. Implementation phases

Per AGENTS.md rule 20 — one phase at a time, user verifies before next phase.

### Phase 1 — Backend input state machines
1. Flyway migration: new `device_states` columns + `device_alarm_events` table.
2. `CanonicalAlertService.finalizeIncidentSilently` + unit test.
3. `MachineInputStateService` (AC edge persistence + SOS pulse handling + alarm-event logging per §4.8A, per-pulse logging at DEBUG) + unit tests.
4. `FenceFaultTimeoutSweeper` + unit tests.
5. `DeviceEventConsumer` routing for `0x01`/`0x4C`/`0x4D`.
6. Config keys in `application.yml`.
7. Retire `BatteryStateAlertService` + removal from `TelemetryConsumer`.
8. **Verification:** deploy to production backend, live bench test with the physical device (repeat the bench tests; observe incident open once, no per-pulse DB writes, auto-finalize 35 s after pulses stop, correct occurrence count).

### Phase 2 — State exposure (REST + WebSocket)
1. Extend broadcast payload + immediate broadcasts on state transitions.
2. Extend `TelemetryLatestDto` / machine detail response.
3. **Verification:** curl/websocket-client check of both paths while toggling inputs.

**Implementation notes (from Phase 1 review):**
- `device_states` rows are created lazily — a device whose telemetry never carried `fencingState` may have no row until the first input alarm upserts one. REST reads must **LEFT JOIN** `device_states` and treat missing rows as `UNKNOWN` / inactive, never error.
- The input-service upserts never touch the `online`/`relay_state` columns, and the telemetry upsert never touches input columns — the writers are disjoint by column; verify this stays true when extending broadcasts.

**Implementation notes (from Phase 2 review) — mobile merge rules:**
- **Clock domains differ by frame type**: regular telemetry frames carry `timestamp` = device-measurement time; input-state transition broadcasts carry `timestamp` = server time. The client must therefore use **last-write-wins** merging for `inputChargingState`/`fenceFaultActive` — never timestamp comparison. (For measurement fields the existing device-time freshness logic is unaffected.)
- **Accepted race (documented, not fixed)**: a regular frame that read input state *just before* a transition can arrive at the client *after* the transition broadcast and briefly overwrite the bulb with the stale value. Window is milliseconds per frame; probability negligible; self-corrects at the next frame (seconds-to-minutes). Eliminating it would require sequencing infrastructure disproportionate to the impact.
- **REST JSON omits null input fields** (Jackson `non_null` inclusion) — mobile must treat an absent key as "no data yet", not as OFF/inactive.

**Implementation notes (from Phase 3 review) — rollout ordering hazard:**
- **Old app + new backend is the dangerous combination**: app versions still in the field decode bulbs from battery levels. Once the backend stops feeding the encoding, the real battery percentage will eventually drift through 60/40/20 and light false charging/fault bulbs on those old installs. Mitigation: release the mobile update first (or simultaneously), communicate the update, and consider a minimum-version gate if the fleet's update adoption lags.
- **New app + old backend is safe**: input fields absent → bulbs honestly show no-report instead of wrong states.
- The transient loading path (REST in flight) shows unknown bulbs briefly — intended, never fabricated.


### Phase 3 — Mobile bulbs
1. Extend telemetry models + providers.
2. Rewire the two bulbs; delete battery-encoding derivation.
3. l10n unchanged (labels already exist).
4. Widget tests + goldens; `flutter analyze`, `flutter test` clean.
5. **Verification:** APK on physical device against production — bulbs respond within seconds to AC toggling and fault injection; single notification per fault episode.

### Phase 4 — Cleanup & rollout
1. Resolve stale legacy incidents (runbook SQL).
2. Monitor occurrence counts & notification volume for a week.
3. Update `docs/YANTRAGO_PROJECT_STRUCTURE.md` if section 11 contracts changed.

---

## 9. Product decisions — CONFIRMED 19 Dec 2026

1. **Fleet-wide replacement confirmed.** All production machines are BR05 7-wire devices with AC+SOS wiring. Old battery-encoding logic is deleted globally — no per-device switching.
2. **T_CLEAR = 35 s** default. Configurable via `fence-fault.pulse-clear-timeout-seconds` in `application.yml` / environment variable — changing it later requires only a config edit + backend restart, no code changes.
3. **No charging notification** — bulb only (unchanged from current UX).
4. **Silent fault-clear** — no resolution notification (unchanged from current UX). Rationale reinforced: timeout-based clearing cannot distinguish "fault fixed" from "device offline/battery died", so a clear-notification could be wrong.
5. **Manual SOS button press** opening a ~35 s fault episode is accepted. Documented behavior; installation practice may disable the button physically if it becomes a problem.
6. **Raw alarm event log included.** `device_alarm_events` table records AC edges and fault episode boundaries — never individual pulses.

---

## Appendix A — Production test evidence (19 Dec 2026, IMEI 866221071626621)

```text
AC input (both edges, ~1 s latency):
  12:30:35  0x4C  AC ON
  12:31:46  0x4D  AC OFF
  12:31:46  0x4C  AC ON
  12:31:47  0x4D  AC OFF

SOS continuous hold test (12:37:08 → 12:39:27):
  12:37:08  0x01  single trigger, nothing more during 2m20s hold

SOS press-release cycling:
  12:46:06/17/26/38/45/55  — one 0x01 per press, no merging

Fault-line connected (real machine behavior):
  15:15:29 → 15:17:09+  continuous 0x01 every ~4–5 s
```

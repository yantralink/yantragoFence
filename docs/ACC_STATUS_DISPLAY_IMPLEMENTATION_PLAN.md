# ACC-Based Machine Status Display — Implementation Plan

**Status:** Phases 0–3 IMPLEMENTED and verified (15 December 2026), awaiting deployment. Phases 4 and 5 deferred by product owner — to be picked up later.  
**Created:** 15 December 2026  
**Scope:** Change the four machine status displays in the mobile app so they follow the device's **ACC (ignition) input** instead of the **relay/fencing state**. The Turn ON / Turn OFF buttons, the command pipeline and the relay protocol stay exactly as they are.

Follow `AGENTS.md` rule 20: implement one phase at a time, stop after each phase, and wait for user approval before starting the next phase.

---

## 1. Requirement

These four displays change their data source:

| # | Screen | Element | Today | After |
|---|--------|---------|-------|-------|
| 1 | Machine List | `MACHINE ON` / `MACHINE OFF` pill | relay | ACC |
| 2 | Machine List | `Fence Status` strip (shield, dot, `ON`/`OFF`, detail line) | relay | ACC |
| 3 | Machine Details | Hero: `Machine Running` / `Machine Stopped` | relay | ACC |
| 4 | Machine Details | `Machine Status` card `ON` / `OFF` | relay | ACC |

Mapping:

| `ignitionOn` | Display |
|--------------|---------|
| `true` | ON / Machine Running |
| `false` | OFF / Machine Stopped |
| `null` | Status unknown (never shown as OFF) |

### Must not change

- `OnOffButton` behaviour, texts, pending state and snackbars.
- `POST /api/v1/commands`, `CommandService`, `CommandResultProcessor`, `CommandStateMachine`, `CommandTimeoutScheduler`.
- Command audit rows (`machine_commands`, `command_attempts`).
- RabbitMQ contracts in `shared/`.
- Gateway dispatch, `RELAY,0#` / `RELAY,1#` polarity, reply parsing, `PendingCommandRegistry`.
- TCP protocol parsing (rules 13 and 16).
- Schedules, which dispatch through the same command path.
- `device_states.relay_state`, which is still written and still returned as `fencingState`.

---

## 2. Current state

### How the four displays are derived

All four call one function, `machineOnOffStatus()` in `mobile/lib/features/machines/widgets/listing/machine_status_style.dart`:

```dart
if (machine.isFencingOn) return MachineOnOffStatus.on;    // fencingState == 'ON'
if (machine.isFencingOff) return MachineOnOffStatus.off;  // fencingState == 'OFF'
return MachineOnOffStatus.unknown;
```

Callers:

- `machine_card.dart` — pill and `FenceStatusStrip`.
- `machine_detail_page.dart` (`_heroFor`) — hero text.
- `detail_info_grid.dart` — `Machine Status` card.
- `machine_status_labels.dart` (`machineStateLabel`) — strip detail line `Fence ON · confirmed` / `Fence OFF · confirmed`, read from `isFencingOn` / `isFencingOff` directly.

### Where ACC already exists

No new ingestion is needed. ACC already flows end to end:

- Gateway `ConcoxV5ProtocolHandler`: heartbeat `0x13` Terminal Info bit `0x02`, GPS `0x22` ACC byte bit `0x01`, alarm `0x26` Terminal Info bit `0x02`.
- `TelemetryMessage.ignitionOn` / `LocationMessage.ignitionOn` over RabbitMQ.
- `TelemetryConsumer` writes `devices.ignition_on` with `COALESCE`, so a null never overwrites a known value.
- `MachineDto.ignitionOn` and `TelemetryLatestDto.ignitionOn` over REST.
- `TelemetryBroadcastService` sends `ignitionOn` on `/topic/telemetry/{machineId}`.
- Mobile `Machine.ignitionOn` and `Telemetry.ignitionOn` are already parsed.

### Refresh behaviour today

- Machine List has no live socket. It reloads on pull-to-refresh, on app resume, after a command reaches `DONE`, and when an open details screen sees a `fencingState` change.
- Machine Details keeps `telemetrySocketProvider` and `commandSocketProvider` connected. The info grid already merges live telemetry over the REST snapshot, but the hero and the `Machine Status` card read only the REST `Machine` object.

---

## 3. Observations and risks

1. **ACC wiring is the main risk.** `AnalyticsService` documents that on deployed units the ACC wire is not connected and `ignition_on` stays `false` while the fence is on. On such a unit every display would show OFF permanently after this change. Phase 0 measures this before any code changes.

2. **A successful Turn ON will not flip the display by itself.** The command still completes on the relay reply. The display changes only when the device next reports ACC (heartbeat, GPS packet or ACC alarm). Users will see a delay between "command completed" and the status changing, and the delay depends on the device's reporting interval.

3. **Two ACC sources feed one column.** The GPS packet ACC byte and the heartbeat Terminal Info bit both write `devices.ignition_on`. If a device reports them inconsistently the display will flip between ON and OFF. Phase 0 checks for this in the data.

4. **Fencing-protocol devices never report ACC.** `FencingProtocolHandler` forwards no ignition value, so `YANTRAGO_FENCING` machines would always show "Status unknown". Production is Concox-only today according to the code comments; this needs a decision before fencing devices go live.

5. **There is no ACC timestamp.** `devices.last_telemetry_at` is updated by every telemetry message, including voltage-only and relay-only ones, so it cannot tell how old the ACC value is. An offline machine keeps its last ACC value indefinitely (the relay-based display has the same property today). Phase 3 addresses this.

6. **Label wording.** After the change, the `Fence Status` title and the `Fence ON · confirmed` detail line describe ACC, not the fence relay. "Confirmed" refers to command confirmation, which no longer applies.

7. **Notification wording will disagree with the screen.** `MACHINE_ON` / `MACHINE_OFF` notifications are sent when a relay command completes. `ACC_ON` notifications say "Ignition ON / Engine started". A user can receive "Machine Turned On" while the screen still shows OFF. Not in scope, but it should be decided.

8. **Analytics stays relay/command-based.** ON sessions in the Analytics tab are derived from `DONE` commands, so the session timeline can disagree with the ACC-based status. Not in scope.

9. **Dead code.** `mobile/lib/features/machines/widgets/machine_info_card.dart` is not referenced anywhere. It is an older ACC-based chip. Rule 23 says no dead code; Phase 1 proposes deleting it.

10. **Stale l10n descriptions.** `@machineRunning`, `@machineStopped` and `@metricLabelMachineStatus` already describe ACC, while `@machinePillOn`, `@fenceStateOn` and the `stateFence*Confirmed` keys describe device-confirmed relay state. These are updated in Phase 1.

---

## 4. Decisions

| # | Decision | Outcome |
|---|----------|---------|
| D1 | ACC only, or fall back to relay when ACC is `null`? | **Decided: ACC only.** No relay fallback. |
| D2 | Keep the title `Fence Status` on the list strip? | **Decided: keep the title for now**, change the detail line to `Machine running` / `Machine stopped`. May be renamed later. |
| D3 | Should the Machine List update live? | **Decided: no live list for now.** Refresh on resume, pull-to-refresh, command completion, and ACC change seen by an open details screen. Live list is costed as optional Phase 5. |
| D4 | Should an old ACC value expire to "Status unknown"? | **Decided: yes**, as Phase 3, after Phase 1–2 are verified in the field. |
| D5 | Fencing-protocol devices? | Open. Proposed: accept "Status unknown" for now; revisit before they go live. |
| D6 | Notification wording (observation 7)? | Open. Proposed: separate follow-up (Phase 4). |

---

## 5. Phases

### Phase 0 — Field verification (no code change)

**Status: database analysis COMPLETE on production (`yantrago-prod-01`, 15 December 2026). Results at the end of this section. Bench test still pending.**

Goal: confirm that ACC is a usable signal on the deployed fleet.

Read-only queries against production (or a recent copy):

```sql
-- ACC value against relay state, per device
SELECT d.ignition_on, ds.relay_state, COUNT(*)
FROM devices d
LEFT JOIN device_states ds ON ds.device_id = d.id
WHERE d.is_active
GROUP BY d.ignition_on, ds.relay_state
ORDER BY 3 DESC;

-- Devices whose ACC has ever been true in the last 30 days
SELECT COUNT(DISTINCT device_id)
FROM location_history
WHERE ignition_on = true AND recorded_at > now() - interval '30 days';

-- Actionable list: machines that look wrongly wired or unwired.
-- relay confirms ON but ACC is false/unknown — these would display OFF/unknown after the change.
SELECT m.machine_id, m.name, d.imei, d.ignition_on, ds.relay_state, d.last_telemetry_at
FROM devices d
JOIN machines m ON m.id = d.machine_id
LEFT JOIN device_states ds ON ds.device_id = d.id
WHERE d.is_active
  AND ds.relay_state = 'ON'
  AND (d.ignition_on IS DISTINCT FROM true)
ORDER BY d.last_telemetry_at DESC NULLS LAST;
```

Bench test on one ACC-wired unit:

- Send Turn ON, measure the time until `devices.ignition_on` becomes `true`.
- Send Turn OFF, measure the time until it becomes `false`.
- Check gateway logs for heartbeat ACC and GPS ACC disagreeing (observation 3).

Exit criteria: the share of active devices reporting ACC correctly is acceptable to product, and the ON/OFF delay is known. If most devices show `ignition_on = false` with `relay_state = ON`, stop and revisit the requirement.

#### Phase 0 results (production, 15 December 2026)

Fleet composition: 17 active device rows, but only **4 real devices reporting GPS in the last 30 days** (YG000014, YG000012, YG000009, YG000010). The rest are seed/test devices (IMEIs starting 999…, 123…) or real devices with no recent data (YG000006, YG000008, YG000011, YG000013).

1. **ACC is wired and transitions on all 4 actively reporting devices.** Every one of them has both `true` and `false` points in `location_history` within 30 days. The `AnalyticsService` comment that "ACC is not wired on deployed units and stays false" is **outdated** — it no longer describes the current fleet.

2. **YG000010 (Shubham Hedau) is the clean reference.** Its rare ACC=true points are clustered in time blocks (16 Nov 14:47–15:42, 17 Nov 02:54 and 08:13–08:15) — consistent with real machine-usage periods, not noise. ACC is a plausible machine-running signal on a properly wired unit.

3. **YG000014 (MSF-50 Metal) shows contradictory data.** There are `location_history` rows at the *same timestamp* with opposite ignition values (e.g. 15 Dec 07:03:50 has both `t` and `f`). Either the two ACC sources (GPS `0x22` byte vs alarm `0x26` Terminal Info) disagree, or duplicate packets carry different values — observation 3 confirmed in the field. It also flips heavily on some days (30 flips in 52 points on 14 Dec), though those days coincide with intensive manual ON/OFF command testing, so real machine switching cannot be ruled out as the cause.

4. **Polarity is unclear and possibly inverted on YG000014.** After DONE `OFF` commands the next GPS point often shows ACC=true; after DONE `ON` commands it often shows ACC=false. Commands in the test data were sent seconds apart, so this is not conclusive — but if ACC turns out to be wired inverted (or to a point that is low while the machine runs), the display logic must know. **The bench test decides this.**

5. **No device sends ACC alarm events.** The `alerts` table has zero `ACC_ON` rows — devices are not configured to emit BR05 alarm codes `0xFE`/`0xFF`. ACC changes therefore propagate only at normal GPS/heartbeat cadence, never instantly. This directly affects how fast the UI can flip after a real state change.

6. **3 machines currently show relay=ON with ACC=false and fresh telemetry** (YG000014, YG000012 today; YG000006 is stale since 7 Nov). Given findings 3–4 this cannot yet be attributed to wiring; it may be polarity, noise, or genuine moment-in-time state.

#### Remaining Phase 0 work — bench test (required before Phase 1)

On one ACC-wired unit (suggest YG000014 or a bench unit):

1. Note the time, send Turn ON, watch `devices.ignition_on` once a minute until it flips; record the delay.
2. Send Turn OFF, same measurement.
3. Physically confirm what the ACC input is wired to: machine power input (stable) or fence output / pulsed line (would oscillate — fences pulse ~1 Hz, which could explain the flipping).
4. Compare with what the machine actually did — this establishes the polarity question from finding 4.
5. Optional: check whether the device can be configured to emit ACC alarm events (`0xFE`/`0xFF`) for near-instant state changes.

### Phase 1 — Mobile: switch the four displays to ACC (REST snapshot)

**Status: IMPLEMENTED (15 December 2026), awaiting user verification.** Notes on deviations from the original steps:

- ACC wiring confirmed by product owner — bench test on physical polarity still recommended but not blocking.
- `machineOnOffStatus` now derives from `ignitionOn` with an optional `liveIgnitionOn` override (used in Phase 2); relay/fencing state and connectivity no longer affect it.
- `machineStateLabel` uses `ignitionOn`; `stateFenceOnConfirmed`/`stateFenceOffConfirmed` texts changed to `Machine running`/`Machine stopped` (en/hi/mr) per D2. Key names kept — renaming keys would touch every locale for no functional gain.
- `isFencingOn`/`isFencingOff`/`isIgnitionOn` getters removed from `Machine` (nothing referenced them); `fencingState` field kept since the API still returns it.
- `machine_info_card.dart` deleted — confirmed unreferenced.
- `machineStateConfirmationNote` text left unchanged ("Machine state changes only after device confirmation.") — still accurate for ACC, since the state flips only when the device reports it.
- The OnOffButton guard test already existed (`Turn ON sends FENCING_ON`, `Turn OFF sends FENCING_OFF`) — no new test needed; both pass unchanged, proving the command flow is untouched.
- Goldens regenerated for `machine_card_*` and `machine_listing_widgets_*` — only the strip detail line text changed visually.
- Verification: `flutter analyze` 64 info-level lints (baseline 65), no errors/warnings; `flutter test` — all 547 tests pass.

Tier: Medium. Mobile only. No backend, gateway, shared or database change.

1. `machine_status_style.dart`
   - Change `machineOnOffStatus` to derive from ACC, with an optional live override:
     ```dart
     MachineOnOffStatus machineOnOffStatus(Machine machine, {bool? liveIgnitionOn}) {
       final ignitionOn = liveIgnitionOn ?? machine.ignitionOn;
       if (ignitionOn == null) return MachineOnOffStatus.unknown;
       return ignitionOn ? MachineOnOffStatus.on : MachineOnOffStatus.off;
     }
     ```
   - Rewrite the doc comment: ACC decides ON/OFF; relay state and connectivity do not.
   - `MachineOnOffStatus`, `MachineStatusStyle` and `DetailStatusStyle` are unchanged, so colours, icons and layout stay the same.
2. `machine_status_labels.dart`
   - `machineStateLabel`: replace the `isFencingOn` / `isFencingOff` branches with the ACC status. Fault and in-stock branches unchanged.
3. `models/machine.dart`
   - Remove `isFencingOn`, `isFencingOff` and `isIgnitionOn` if nothing references them after steps 1–2. Keep the `fencingState` field; the API still returns it.
4. `machine_card.dart`, `machine_detail_page.dart`, `detail_info_grid.dart`
   - No logic change in this phase; they pick up the new derivation through `machineOnOffStatus`.
5. Localization (`app_en.arb`, `app_hi.arb`, `app_mr.arb`, same keys and order, then `flutter gen-l10n`)
   - Replace `stateFenceOnConfirmed` / `stateFenceOffConfirmed` texts per decision D2.
   - Update `@` descriptions of `machinePillOn`, `machinePillOff`, `machinePillUnknown`, `fenceStateOn`, `fenceStateOff`, `detailStatusUnavailable` to say ACC.
   - Review `machineStateConfirmationNote` ("Machine state changes only after device confirmation."); reword if product wants it to mention the device report.
6. Delete `machine_info_card.dart` (observation 9), after confirming again that nothing imports it.
7. Tests
   - `test/features/machine_listing_widgets_test.dart`: rewrite the `machineOnOffStatus` group for `ignitionOn` true / false / null, and assert that `fencingState` no longer affects the result.
   - Update fixtures in card, list page and detail page tests that set `fencingState` to drive ON/OFF so they set `ignitionOn` instead.
   - Add a test that `OnOffButton` still posts `FENCING_ON` / `FENCING_OFF` (guard for "must not change").
   - Regenerate goldens only if they differ: `machine_card_*`, `machine_listing_widgets_*`, `machine_list_page_light`, `machine_detail_*`.
8. Verification (from `mobile/`)
   - `D:\flutter\bin\dart format <changed files>`
   - `D:\flutter\bin\flutter analyze` (baseline: 65 info-level lints, no errors or warnings)
   - `D:\flutter\bin\flutter test`

Result after Phase 1: all four displays follow ACC, updated whenever the machine is re-fetched.

### Phase 2 — Mobile: live ACC on Machine Details and list refresh

**Status: IMPLEMENTED (15 December 2026), awaiting user verification.** Notes on implementation:

- Shared merge extracted to `lib/features/machines/providers/effective_telemetry.dart` — `effectiveTelemetry()` (REST + machine-field fallback), `mergeLiveTelemetry()` and `isLiveTelemetryUsable()` (moved out of `detail_info_grid.dart`, same logic).
- Hero (`machine_detail_page.dart`) and Machine Status card (`detail_info_grid.dart`) both read the merged value and pass it as `liveIgnitionOn` to `machineOnOffStatus` — they cannot disagree.
- `telemetry_socket_provider.dart` tracks `_lastIgnitionOn` next to `_lastFencingState`; a non-null ACC change invalidates `machineDetailProvider` and `machineListProvider` once per transition (first frame after connect counts as a transition since state is reset to null on reconnect — same behavior as fencingState). Repeated values, null frames and GPS-only frames never refresh.
- Tests: realtime invalidation test rewritten for ACC (first report / repeat / transition / fencing still works); detail page tests added — live ACC ON flips hero + card together, live ACC off overrides a REST-reported ON consistently, and a dynamic frame-arrives-after-render test drives `handleTelemetryFrame` mid-test (post-review gap fix).
- Backend chain verified during review: `TelemetryConsumer` updates `devices.ignition_on` BEFORE `TelemetryBroadcastService.broadcastTelemetry` publishes the frame, so the invalidation-triggered REST refetch always reads the new value. Frames carry `ignitionOn` (null for GPS-only frames — never triggers invalidation).
- Verification: `flutter analyze` 64 info-level lints (baseline 65), no errors/warnings; `flutter test` — all 550 tests pass. No golden changes needed (visuals unchanged).

Tier: Medium. Mobile only.

1. Extract the REST + live merge logic from `detail_info_grid.dart` into one shared helper (REST snapshot from `machineTelemetryProvider` / machine fields, live frame from `telemetrySocketProvider`, existing `isLiveTelemetryUsable` guard), so the hero and the `Machine Status` card read the same effective `ignitionOn` and cannot disagree.
2. `machine_detail_page.dart`
   - Watch `telemetrySocketProvider(machineId)` and `machineTelemetryProvider(machineId)`.
   - Pass the merged value to the hero: `machineOnOffStatus(machine, liveIgnitionOn: ...)`.
3. `detail_info_grid.dart`
   - Use the merged `telemetry.ignitionOn` for the `Machine Status` card.
4. `telemetry_socket_provider.dart`
   - Track `_lastIgnitionOn` next to `_lastFencingState`. When a frame carries a non-null `ignitionOn` that differs from the last one, invalidate `machineDetailProvider(machineId)` and `machineListProvider`, so the list is correct when the user goes back. ACC transitions are rare (ignition on/off), so the occasional full list refetch is acceptable.
   - Keep the existing `fencingState` invalidation.
5. Tests
   - `handleTelemetryFrame`: ACC change invalidates once; repeated same value and null frames do not.
   - Detail page: hero and `Machine Status` card switch when a live frame changes ACC, and both show the same state.
6. Verification: same commands as Phase 1.

Result after Phase 2: Machine Details updates within one device report; Machine List is correct on return, on resume and on pull-to-refresh.

### Phase 3 — ACC freshness

**Status: IMPLEMENTED (15 December 2026), awaiting user verification.** Notes on implementation:

- Freshness constant fixed from production cadence measurements: heartbeats carrying ACC arrive every ~60 s on YG000014 and ~300 s on YG000010 — slowest fleet heartbeat is 5 minutes, so the constant is 3 × 5 min = **15 minutes** (`kAccFreshnessWindow` in `mobile/lib/models/telemetry.dart`, shared by the status derivation and the telemetry merge).
- Migration `V61__add_ignition_updated_at_to_devices.sql`: `ignition_updated_at TIMESTAMPTZ`, same type as `last_telemetry_at` (V33). Additive, no backfill.
- `TelemetryConsumer.updateDeviceState` sets `ignition_updated_at = COALESCE(?, ignition_updated_at)` with the device measurement time (`recordedAt`) only when the message carries non-null `ignitionOn` — GPS-only frames never advance it. Same clock domain as `last_telemetry_at`.
- `Device`, `MachineDto`, `TelemetryLatestDto` expose `ignitionUpdatedAt`; `MachineService` wires it into both the machine DTO and the latest-telemetry endpoint. No new endpoints, no authorization surface change.
- Mobile: `Machine` and `Telemetry` parse `ignitionUpdatedAt`. `machineOnOffStatus` treats REST ACC as unknown when the timestamp is missing or older than 15 minutes; a live socket override is trusted as-is because the merge's 5-minute usability guard already drops dead-socket data. `mergeLiveTelemetry` drops stale REST ACC before merging so a stale value can never reach the live-override path; live-reported ACC is never freshness-dropped.
- Deployment note: pre-V61 rows have `ignition_on` but NULL `ignition_updated_at`, so machines show "Status unknown" until the next ACC-bearing heartbeat arrives (~1–5 minutes after backend deploy — self-healing, no backfill needed).
- Tests: `TelemetryConsumerTest` updated for the 8-parameter UPDATE plus freshness cases (ACC present advances the timestamp, GPS-only does not). Mobile: `machineOnOffStatus` fresh/stale/missing/live-override tests in `machine_listing_widgets_test.dart`; new `test/features/effective_telemetry_test.dart` with 6 merge-level tests (fresh survives, stale dropped, missing dropped, live overrides stale, GPS-only live frame falls back correctly, other fields untouched). All fixtures updated to carry fresh `ignitionUpdatedAt`.
- One flaky failure observed in `command_status_realtime_test.dart` (timing-based polling test) — passes in isolation and on full-suite re-run; unrelated to this phase.
- Verification: backend `./gradlew :backend:test` BUILD SUCCESSFUL; mobile `flutter analyze` 64 info-level lints (baseline), no errors/warnings; `flutter test` all pass.

Post-review gap fix (verification pass, 15 December 2026):

- **Gap: `machineStateLabel` bypassed freshness.** The list card's strip detail line read raw `ignitionOn`, so a stale machine would show an UNKNOWN pill but a "Machine running" detail line on the same card. Fixed: the running/stopped label now requires `isAccFresh(m.ignitionUpdatedAt)`, matching `machineOnOffStatus` exactly. Regression test added in `machine_card_test.dart` (stale ACC → pill and detail line both unknown).
- **Rollout ordering note:** the backend must deploy before the mobile app update ships. If the app goes out first, every machine shows "Status unknown" because the API does not return `ignitionUpdatedAt` yet. Backend-first deployment is safe for the old app (unknown JSON fields are ignored) and the new column self-heals within one heartbeat per device.
- All other display paths audited: hero and Machine Status card read the freshness-filtered merge, the list pill/strip use `machineOnOffStatus` + fixed `machineStateLabel`, no other code in `lib/` reads `ignitionOn` for display.

Original steps (kept for reference):

Tier: Major (schema change). Confirmed by decision D4.

1. Migration `database/migrations/V<next>__add_ignition_updated_at_to_devices.sql`
   - `ALTER TABLE devices ADD COLUMN ignition_updated_at TIMESTAMPTZ;` (same type as `last_telemetry_at`, see V33). Additive, no backfill.
2. Backend
   - `TelemetryConsumer.updateDeviceState`: set `ignition_updated_at` only when the message carries a non-null `ignitionOn`.
   - `Device`, `MachineDto`, `TelemetryLatestDto`: expose `ignitionUpdatedAt`.
   - Unit tests for the consumer: non-null ACC updates the timestamp, null ACC leaves it.
3. Mobile
   - Parse `ignitionUpdatedAt`; `machineOnOffStatus` returns `unknown` when the value is older than a named constant (proposed: 3 × the device heartbeat interval, value fixed after Phase 0).
   - Tests for fresh, stale and missing timestamps.
4. Review with the Major-tier checklist in `AGENTS.md` section 24.

### Phase 4 (optional) — Wording alignment

**Status: DEFERRED by product owner (15 December 2026) — do later.**

Only if decision D6 is taken up: review `MACHINE_ON` / `MACHINE_OFF` / `ACC_ON` notification templates and the notification preference catalogue text so they do not contradict the ACC-based screen. Template changes go through a Flyway migration.

### Phase 5 (optional) — Live Machine List

**Status: DEFERRED by product owner (15 December 2026) — do later.** Not planned now (decision D3). Three ways to do it later, smallest first:

| Option | What it is | Code size | Trade-off |
|--------|-----------|-----------|-----------|
| A. Timed refresh | Re-fetch `machineListProvider` every 30–60 s while the list is visible and the app is in the foreground. | Mobile only, about 30 lines plus one test. | Not truly live. The list endpoint fetches every page and `MachineService.toDto` runs several queries per machine, so this adds steady backend load for large fleets. |
| B. One list socket, per-machine subscriptions | A single STOMP connection on the list page that subscribes to the existing `/topic/telemetry/{machineId}` for each listed machine and keeps a `machineId → ignitionOn` map. | Mobile only: one new provider (about 150–200 lines, mostly the existing socket pattern, which should be extracted into a shared base instead of copied a fourth time), a small change in `machine_card.dart`, tests. No backend change; subscription authorization already exists in `StompChannelInterceptor`. | The phone receives every heartbeat and GPS frame of every listed machine. Fine for a customer with a few machines; needs a cap (for example the first 20 machines) for org admins with large fleets. |
| C. Dedicated status-change topic | Backend publishes only ACC transitions to a per-user destination; the list subscribes once. | Backend + mobile: transition detection in `TelemetryConsumer`, a new broadcast method, a new authorization rule in `StompChannelInterceptor` (customers may only see their assigned machines, so an org-wide topic is not enough), a mobile provider, tests on both sides. | Most efficient at scale, but the largest change and it touches WebSocket security. |

Recommendation if this is wanted later: option B with a cap; move to option C only if fleet sizes make B too chatty.

---

## 6. Files touched

| Phase | Files |
|-------|-------|
| 1 | `mobile/lib/features/machines/widgets/listing/machine_status_style.dart`, `mobile/lib/features/machines/widgets/machine_status_labels.dart`, `mobile/lib/models/machine.dart`, `mobile/lib/l10n/app_en.arb`, `app_hi.arb`, `app_mr.arb`, generated l10n, delete `mobile/lib/features/machines/widgets/machine_info_card.dart`, tests and goldens |
| 2 | `mobile/lib/features/machines/pages/machine_detail_page.dart`, `mobile/lib/features/machines/widgets/details/detail_info_grid.dart`, `mobile/lib/features/machines/providers/telemetry_socket_provider.dart`, tests |
| 3 | new Flyway migration, `TelemetryConsumer.java`, `Device.java`, `MachineDto.java`, `TelemetryLatestDto.java`, `MachineService.java`, `mobile/lib/models/machine.dart`, `mobile/lib/models/telemetry.dart`, `machine_status_style.dart`, tests |

Not touched in any phase: `device-gateway/**`, `shared/**`, `CommandService`, `CommandResultProcessor`, `CommandStateMachine`, `CommandTimeoutScheduler`, `CommandController`, `on_off_button.dart`, `command_provider.dart`, `command_socket_provider.dart`, schedule services.

---

## 7. Acceptance checks

- With `ignitionOn = true` and `fencingState = OFF`, all four displays show ON.
- With `ignitionOn = false` and `fencingState = ON`, all four displays show OFF.
- With `ignitionOn = null`, all four displays show the unknown state, never OFF.
- Turn ON / Turn OFF send the same request as before and the command reaches `DONE` on the relay reply, regardless of ACC.
- `device_states.relay_state` is still updated by commands and heartbeats.
- On Machine Details, an ACC change from the device changes the hero and the `Machine Status` card without a manual refresh (Phase 2).
- `flutter analyze` stays at the baseline and `flutter test` passes.

## 8. Rollback

Phases 1 and 2 are mobile-only and are reverted by shipping the previous derivation. Phase 3 adds one nullable column; the previous app and backend versions ignore it.

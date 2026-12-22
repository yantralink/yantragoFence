# BR05 4-wire fence fault and charging - implementation plan

**Status: Phase 5 controlled-release preparation completed locally. No release
action is approved or started. Legacy behavior remains the default. No live
cutover, production migration, deployment or load test has occurred.**
Baseline: `b2e379b`. Follow `AGENTS.md` rule 20: deliver one phase at a time.
At every stop, report changes, test evidence, skipped checks and remaining risks.
Ask the owner to verify the result and explicitly approve the next phase.

**Release decision:** use deterministic local tests, a small isolated integration
run and a real-device pilot. A 10,000-device simulation is optional, deferred
until isolated infrastructure is available. It is not a prerequisite for any
phase. A successful pilot is not proof of 10K capacity.

## 1. Outcome and boundaries

The backend calculates both bulbs from BR05 battery level, measured external
voltage and reported ACC. The same fault decision drives incidents. After one
compatible mobile release, an operator can change supported rules in an
external YAML file without a Play Store release, JAR rebuild or restart.

- No Super Admin UI, new microservice, Firebase dependency or mobile polling.
- Preserve the gateway, TCP parsing, RabbitMQ contracts, raw telemetry history,
  relay commands, ACC display and external battery percentage tile.
- Do not use relay state as ACC, the raw `charging` bit as the green bulb, or
  SOS/AC input edges as substitutes for these rules.
- One fleet-wide ruleset initially. Verify fleet compatibility before general
  activation. Per-hardware mappings and general-purpose expressions are out of scope.
- New input types or operators may require backend code. Configuration cannot
  create battery levels the gateway never emits.

## 2. Accepted decisions and test oracle

Use exact battery codes, not ranges. `V` is external voltage in volts, not
the displayed battery percentage. The voltage gate applies only to the 0%
branches in both rules. **Exactly 10.0 V qualifies.** No rounding the display
value before comparison, no hysteresis and no delay in this release.

```text
fault    = ACC_ON AND (battery == 20 OR (battery == 0 AND V >= 10.0))
charging =             battery == 40 OR (battery == 0 AND V >= 10.0)
```

| Internal battery | Voltage | ACC | Red: fault | Green: charging |
|---|---|---|---|---|
| 100%, 80%, 60%, 10% | Any | Any | OFF | OFF |
| 40% | Any | ON or OFF | OFF | ON |
| 20% | Any | ON | ON | OFF |
| 20% | Any | OFF | OFF | OFF |
| 0% | Above 10 V | ON | ON | ON |
| 0% | Above 10 V | OFF | OFF | ON |
| 0% | Exactly 10 V | ON | ON | ON |
| 0% | Exactly 10 V | OFF | OFF | ON |
| 0% | Below 10 V | ON or OFF | OFF | OFF |

**Incomplete data:** use ON, OFF and UNKNOWN independently for each bulb.
Missing fields in partial packets mean no update. Expired or invalid inputs
are unavailable, never fabricated zeroes. A decisive false AND operand or
true OR operand wins; otherwise propagate UNKNOWN. Examples:

| Available observations | Fault | Charging |
|---|---|---|
| No readings | UNKNOWN | UNKNOWN |
| 40%, no ACC or voltage | OFF | ON |
| 20%, no ACC or voltage | UNKNOWN | OFF |
| 0%, ACC ON, no voltage | UNKNOWN | UNKNOWN |
| 0%, ACC OFF, no voltage | OFF | UNKNOWN |
| 0%, 12 V, no ACC | UNKNOWN | ON |
| 0%, 9.9 V, no ACC | OFF | OFF |

Never infer physical wiring, successful push delivery or device health from
a percentage alone. Compare calculations with bench observations separately.

## 3. Current code and intended changes

| Area | Current behavior | Target |
|---|---|---|
| Gateway `BatteryLevelMapper` | Maps codes to 0, 10, 20, 40, 60, 80, 100 | Keep unchanged; validate YAML against this set |
| `TelemetryConsumer` | Reads previous battery, updates `devices`, broadcasts, evaluates only battery packets | Merge relevant inputs, decide and persist before publishing |
| `BatteryStateAlertService` | Compares old/new percentages against 0, 20, 40 | Consume definite fault transitions; retain canonical alerts |
| `NotificationPreferenceService` | Catalog describes old percentages | Use rule-independent text; do not promise charging pushes |
| `MachineService.getLatestTelemetry`, `TelemetryLatestDto`, `TelemetryBroadcastService` | Raw readings | Add identical server status snapshot |
| Flutter `detail_info_grid.dart` | Fault 0/20/40; charging 0/60 | Render server decisions only in server mode |
| Flutter `telemetry.dart`, `effective_telemetry.dart`, `telemetry_socket_provider.dart` | Merge raw fields from REST and live frames | Merge status independently by revision |

Review [project structure](YANTRAGO_PROJECT_STRUCTURE.md) sections 8 and 11,
[ACC plan](ACC_STATUS_DISPLAY_IMPLEMENTATION_PLAN.md) and existing tests before coding.
`docs/YANTRAGO_IMPLEMENTATION_PLAN.md` referenced by `AGENTS.md` was not present
at planning time; check for a restored or renamed copy before implementation.

## 4. Phase 1 - Rules and safe configuration reload

**Deliverable:** a standalone Java 17 evaluator and configuration loader,
tested but not yet connected to live alerts or customer-facing telemetry.

Proposed server-managed file: `/opt/yantrago/config/machine-status-rules.yml`.
Commit an example and schema documentation, not production overrides. Keep the
file outside the deployment artifact. Provide a configurable path for tests.

```yaml
machine-status:
  version: 1
  fence-fault:
    enabled: true
    require-acc-on: true
    conditions:
      - battery-percentages: [20]
      - battery-percentages: [0]
        minimum-voltage: 10.0
  charging:
    enabled: true
    require-acc-on: false
    conditions:
      - battery-percentages: [40]
      - battery-percentages: [0]
        minimum-voltage: 10.0
```

1. Bind a strict typed schema using a safe YAML reader. OR the conditions;
   AND the fields within each condition. `minimum-voltage` is inclusive.
   Require ACC only where configured. Disabled rules return OFF.
2. Reject duplicate keys, unknown fields, unsupported codes, empty enabled
   rules, invalid types, non-finite or out-of-range voltages and conflicting
   versions. Define the voltage range from verified hardware limits. Allow
   overlap between bulbs. Treat an identical version and content as a no-op.
3. Compile immutable rules once. Pass one snapshot to both evaluations. No
   file, database, Redis or HTTP calls on the evaluator path.
4. Restrict writes to authorized operators. Validate a candidate before atomic
   file replacement. Check for changes about every 30 seconds per instance;
   parse only changes. Publish via one atomic reference swap. Log version,
   checksum, activation time and outcome. Record operator identity in the
   deployment/change log. Do not log secrets or individual routine evaluations.
5. Persist a validated last-known-good copy across restarts. Reject invalid
   reloads and keep serving the last valid version. If neither copy validates
   in server mode, report degraded status, suppress new rule-driven alerts and
   expose unavailable decisions, without stopping unrelated telemetry ingestion.
   Do not silently revert to the old percentage rules.
6. Provide a dry-run validation command using the same parser. Roll back by
   republishing previous content with a higher version. For multiple instances,
   verify matching checksums and coordinate activation before enabling writes.

**Required checks:** JUnit parameterized truth table, 9.99/10.00/10.01 V,
unknowns, disabled rules, changed percentages and ACC requirement, malformed
files, concurrent reads during reload, restart recovery and rollback. Use
temporary files and a controllable clock, not production paths or real sleeps.

### Phase 1 verification and operator notes

The implementation lives in `com.yantrago.api.service.machinestatus`.
Validate the [example](machine-status-rules.example.yml) or a candidate from
the repository root without starting the application or activating the file:

```powershell
.\gradlew.bat :backend:validateMachineStatusRules --args=docs/machine-status-rules.example.yml
.\gradlew.bat :backend:test --tests "com.yantrago.api.service.machinestatus.*"
.\gradlew.bat :backend:test :backend:bootJar
```

The validator checks schema and values, not the running server's version.
Phase 1 verification: the example passed validation, the backend JAR built and
895 backend tests passed (59 in the new package, none skipped). The concurrent
reload test changes the same 20%/ACC ON input from ON/OFF to OFF/ON by replacing
the test rules. It calls the reload method directly, without rebuilding or
waiting for a scheduler. A separate Spring scheduling test verifies two
successive atomic replacements using a 50 ms test interval, including changes
to percentages and voltage. No live traffic or production files were involved.

The loader is **off by default**. For an isolated backend only, the proposed
Spring properties are:

```properties
machine-status.rules-file=/opt/yantrago/config/machine-status-rules.yml
machine-status.backup-file=/var/lib/yantrago/machine-status-rules.last-good
machine-status.reload-ms=30000
```

- The operator owns the source. Provision a separate persistent, service-writable
  backup directory in advance. The backup defaults to `<source>.last-good` if
  unspecified. Atomic replacement in the backup directory must be supported;
  otherwise the candidate is not activated. Do not put the backup in a public
  or ephemeral directory.
- Limit files to 16 KiB. The voltage range 0 through 655.35 V is the unsigned
  16-bit centivolt wire range, not a recommended machine operating range.
  Use an integer version greater than zero. Increment it for **any** byte change,
  even comments or line endings. Publish using an atomic rename on the same
  filesystem. Record operator, time and checksum in the change log.
- Startup reads the backup then checks the primary. Every poll hashes the
  bounded file so same-length edits are detected. Identical active content
  bypasses parsing. Repeated invalid content is not reparsed; transient read
  and backup write failures retry on the next poll even for unchanged bytes.
  Activation logs include version and SHA-256. Missing,
  invalid or older content cannot displace a valid snapshot. With neither
  file usable, `current()` is empty; no synthetic OFF is returned. Phase 2
  must handle this unavailable state and supply freshness-checked inputs.
- Monitor the opt-in Actuator component `/actuator/health/machine-status-rules`
  with existing authorized monitoring access. `UP` means the primary matches
  active rules; `DEGRADED` means a failed reload with a usable snapshot;
  `UNAVAILABLE` means no usable rules. Check the component status, not just
  HTTP success: the custom states do not override an otherwise UP aggregate
  under Spring Boot's default status ordering. Active details include version
  and checksum. The indicator is absent when the loader is disabled.
- The Phase 2 processor is separately opt-in. Keep the loader and processor
  disabled in production until the rollout checks are complete.

**Stop:** demonstrate changing a test YAML without rebuilding. Confirm thresholds,
initial baseline and rollout defaults with the owner before Phase 2.

## 5. Phase 2 - Merge telemetry and manage incidents

**Deliverable:** additive persistence and a switchable backend path. Default
to legacy behavior for existing customers. Shadow evaluation must never write
customer incidents or send notifications. Only one path owns alerts per machine.

### 5.1 Latest state and freshness

- Trace every writer of battery, voltage and ACC, including partial frames and
  alarm forwarding. Verify units, timestamp provenance, normal intervals and
  reconnect behavior on representative devices. Do not assume one combined packet.
- Use the next free Flyway version under `database/migrations/`. Keep V64
  unchanged: its input-edge flags and default false are not a valid baseline
  for these derived decisions. Do not drop or reinterpret historical data.
- Reuse `devices.battery_pct`, `voltage`, `ignition_on` and verified ACC time.
  Add independent battery/voltage observation times and persist both derived
  states, last definite fault, rules version, monotonic status revision and
  next expiry. Scope status to the current device-machine binding. Reset the
  baseline on reassignment. Never backfill freshness from `last_telemetry_at`.
- Use UTC and document observation versus receipt time. Reject older values
  per field; define deterministic equal-time handling and clock-skew limits
  after inspecting actual sources. Never compare unrelated clock domains.
  Duplicates must not refresh an expired observation.
- Start from the mobile ACC freshness policy (15 minutes at baseline). Choose
  battery and voltage windows from measured cadence, including idle devices,
  and document them before activation. Use a clock-driven, indexed, bounded
  expiry job so silence can expire status without waiting for another packet.
  Preserve the last definite fault for incident deduplication across UNKNOWN.

### 5.2 Processing and concurrency

1. Resolve tenant and binding from trusted device records, not message-supplied
   organization IDs. Retain raw history. Skip rule evaluation for unrelated
   packets. A voltage-only or ACC-only change must be sufficient.
2. Serialize updates per device using a short transaction and row lock or
   equivalent conditional update. Reuse existing device access; avoid separate
   lookups for each input. Merge accepted fields and evaluate one rule version.
3. Persist changed decisions and advance revision on visible changes or rule
   activation. Repeated values may refresh their own timestamps but must not
   produce extra incidents or standalone status broadcasts.
4. Make the incident transition durable with the decision, using the existing
   transaction boundary if safe or a durable idempotent handoff. Verify consumer
   acknowledgement and retry behavior: a failed alert write must not disappear
   because the next packet has the same value. Publish only committed state.
   Avoid external push calls while holding a device lock.

### 5.3 Incident policy

| Event | Action |
|---|---|
| First definite reading without prior incident | Establish silent baseline, as today |
| Definite OFF to ON from telemetry | Open one `FENCE_FAULT`; use existing notification preferences |
| ON to ON, including 20% to qualifying 0% | No duplicate |
| ON to OFF, including ACC OFF or voltage below threshold at 0% | Resolve silently |
| Required input expires | Display UNKNOWN; do not resolve just because data is missing |
| Recovery after UNKNOWN | Compare with last definite state, not UNKNOWN |
| Charging change alone | Display only; no charging notification |
| Rule publication or initial switch | Reconcile silently; never generate a fleet-wide push |

Before switching, inspect existing open incidents for the same organization
and machine. Preserve matching incidents, silently resolve confirmed clears,
and record newly eligible configuration-only faults without customer delivery.
Keep historical intervals intact and identify configuration-driven changes.
Do not rewrite history or infer a fault start time before the new rule took effect.

On version change, reconcile in bounded resumable batches. Recheck version,
binding and revision on write. If live traffic arrives first, reconcile the
previous snapshot under the new rules before applying the new telemetry so a
real transition is not confused with a configuration change. Never issue mass
updates in one transaction. Preview impact counts before general activation.

**Required checks:** isolated PostgreSQL migration from V64 and clean install,
partial packet permutations, out-of-order delivery, duplicate/retry races,
restart, expiry, reassignment, tenant isolation, version change during ingestion,
silent reconciliation and exactly one logical fault event on genuine entry.
Mock outbound delivery. Verify no changes to relay commands or ACC display.

### 5.4 Phase 2 implementation and verification record

`V65__br05_derived_status.sql` adds per-field times, decisions, ownership,
revision and expiry to `devices`. An organization or machine reassignment
clears raw latest values and derived state, and establishes a new time boundary.
The V65 trigger silently closes only the old tenant and machine's open fence
fault if no other bound device still monitors it. History is retained. This
binding safeguard applies once V65 is installed, independently of the pilot
flag. Existing V64 data is untouched. `Device` uses Hibernate dynamic updates to avoid writing back
stale readings during unrelated metadata changes.

**Isolated test settings only** (in addition to Phase 1's Spring properties):

```properties
machine-status.processing-enabled=true
machine-status.battery-ttl=PT15M
machine-status.voltage-ttl=PT15M
machine-status.acc-ttl=PT15M
machine-status.sweep-ms=5000
machine-status.sweep-batch-size=100
machine-status.sweep-max-batches=5
machine-status.sweep-budget-ms=1000
```

- Absent or false `processing-enabled`: original consumer and incident logic.
  True requires `machine-status.rules-file`. Empty `machine-status.server-machines`
  means shadow evaluation, with legacy still owning alerts. Only explicitly
  listed machine UUIDs (comma-separated, not IMEIs) use server decisions for
  incidents. The list and TTLs are startup settings; only rule YAML hot reloads.
  Confirm one correct BR05 binding per pilot machine and identical settings
  across consumers. Do not enable a pilot before Phase 3 client compatibility.
- For rollback, first remove pilot IDs with processing still enabled and let
  reconciliation drain. Check `status_server_owned`, incident states and fresh
  raw readings before disabling processing. Avoid mixed owner configurations
  across concurrently consuming instances.
- `TelemetryForwardService` timestamps heartbeat/alarm and 0x94 voltage at
  gateway receipt. Concox GPS ACC uses a device calendar converted to UTC.
  Compare observation instants per field, not against unrelated frame fields.
  First observation wins ties at microsecond precision. Missing timestamps,
  events before the binding boundary and times over 30 seconds ahead of the
  backend do not advance the corresponding status inputs. Validate device UTC
  alignment and skew before rollout; the shared contract has no sequence or
  clock-quality flag. ACC freshness follows the 15-minute mobile convention.
  **Battery and voltage 15-minute defaults are provisional**, not measured
  fleet guarantees. Measure idle, reconnect and powered reporting intervals
  before enabling alerts. Freshness expires at the configured deadline.
- For an eligible packet the normal status path uses one locking binding/input
  SELECT and one combined UPDATE, plus raw history, relay and incident queries
  where applicable. This is the code path count, not a throughput measurement.
  Charging, GSM and relay each have a separate observation time. The enabled
  consumer persists raw history but only forwards accepted fields. Duplicate,
  untimestamped or excessively future-dated observations cannot advance latest
  device time. An auxiliary-only update need not recalculate both bulbs.
- On an inconclusive rules change preserve the last definite fault. An apparent
  rule-only entry on expired inputs sets a pending reconciliation flag, not an
  incident. Wait for fresh confirmation before silently reconciling. A real
  OFF-to-ON change after stale data can still notify.
- The sweep defaults to at most five pages of 100 IDs, with a one-second
  soft budget per invocation checked between devices. It does not interrupt a
  transaction in progress. Resume after the last attempted ID, skip locked
  devices and recheck eligibility before writing. Monitor authorized Actuator
  component `/actuator/health/machine-status-sweep`: `pending` and
  `oldestExpiryLagSeconds` (DEGRADED at 60 seconds). Watch backlog growth
  separately on rule changes. Tune limits on measured DB headroom, not as a
  fleet-wide latency guarantee.
- With processing enabled, three transaction attempts cover history, state,
  alerts and outbox. After exhaustion, publish a persistent copy directly to
  the separate durable `yantrago.telemetry.dlq` through the default exchange.
  The original queue is not redeclared with different arguments. Require a
  correlated publisher ACK with no mandatory return within five seconds;
  otherwise request requeue of the original delivery. This is at-least-once:
  a crash after confirmation can leave duplicates. Do not automatically replay.
- Monitor `/actuator/health/telemetry-recovery` for `pending > 0`, an unavailable
  queue or repeated redeliveries. Inspect the failure type and binding before
  authorized replay. Verify publisher confirms, mandatory returns, queue
  permissions, actual broker routing and restart durability in isolation before
  activation. This application recovery path handles decoded telemetry processing
  failures, not malformed AMQP payloads rejected before listener invocation;
  check broker DLX policy separately for those.
- Verify impact before a rule publication: compare the candidate decisions
  against a representative isolated snapshot and count affected machines.
  Reconciliation is silent; it can change incident history even without pushes.

**Local checks:** 917 backend tests passed, including 15 isolated PostgreSQL
15 tests; backend JAR built and gateway compiled. Three broker-mocked recovery
tests cover ACK, NACK and an unroutable return, not live RabbitMQ delivery.
Tests exercised stale reload recovery, auxiliary ordering, bounded backlog
draining, silent reassignment cleanup, the three-open fixture, partial
inputs, expiry/recovery, eight concurrent duplicates producing one logical
open, transaction rollback/retry, tenant mismatch, reassignment, shadow
ownership, rule recovery and silent reload. An actual JPA/JDBC lifecycle
created one OPEN and one RESOLVED incident with only one outbox event.

For reproducibility, set `BR05_TEST_PG_PORT` to a disposable loopback PostgreSQL
port (local `postgres` database and user, no credentials in source). The
integration tests create isolated schemas and use the actual relevant
migrations, not a production database. Without that variable they skip.

```powershell
.\gradlew.bat :backend:test --tests "*PostgresTest" --rerun-tasks
.\gradlew.bat :backend:test :backend:bootJar
```

**Still required before rollout:** a clean Flyway install and upgrade from
V64 with PostgreSQL/PostGIS. Windows Application Control blocked loading
PostGIS locally, so tests ran the device and alert migration subset through
V65, not the full spatial chain. Confirm physical reporting cadence, broker
failure routing, application compatibility, cohort eligibility and baseline
performance separately. No production device, deployment or 10K simulation
was used.

**Stop:** present state/incident timelines, query counts and chosen freshness
windows. Obtain approval before Phase 3.

## 6. Phase 3 - REST, WebSocket and Flutter

**Deliverable:** one compatible mobile build. Keep the raw `charging` signal
and `batteryPct`/`battery` contracts intact. Add a complete nested snapshot to
latest telemetry REST and the existing `/topic/telemetry/{machineId}` payload:

```json
{
  "machineStatus": {
    "fenceFault": "ON",
    "charging": "OFF",
    "rulesVersion": 1,
    "revision": 12345,
    "evaluatedAt": "2026-12-22T12:34:43Z",
    "validUntil": "2026-12-22T12:49:43Z",
    "validForMs": 899520,
    "boundAt": null
  }
}
```

- Return `ON`, `OFF` or `UNKNOWN` explicitly. Omitted `machineStatus` on a
  partial frame means unchanged. A complete UNKNOWN snapshot must clear a
  previous indication. Include device identity via the enclosing payload.
- During staged rollout the server must return **legacy-equivalent decisions**
  for machines still in legacy mode. Deploy this API before the compatible
  app. Do not embed a second fallback mapping in Flutter. If the snapshot is
  unavailable, show unavailable, not OFF. Retain API compatibility on rollback.
- Order snapshots by revision within the same binding, independently of raw
  telemetry timestamps. Reset on reassignment and refresh REST on reconnect.
  Prevent slow REST responses or older socket frames restoring an old status.
  UIs must not show indefinite live certainty after disconnection; specify
  validity deadlines for cached statuses using the Phase 2 expiry policy.
  Include the server-calculated remaining validity in validForMs so a wrong
  phone clock does not define rule freshness; retain validUntil for ordering,
  diagnostics and compatibility. REST also exposes batteryObservedAt,
  voltageObservedAt, chargingObservedAt and gsmObservedAt when the backend
  has trustworthy independent observation times.
- Reuse existing REST, Riverpod and WebSocket paths. No extra polling or
  subscriptions. Only send separate updates for changes without a regular
  frame, such as expiry or rule activation. Preserve tenant authorization.
- Remove hardcoded level sets and decoding from the grid. Keep original
  visuals, accessible unknown labels, translations, voltage-derived external
  battery tile, ACC status, controls and unrelated measurements unchanged.

**Required checks:** backend DTO/socket contract and authorization tests;
Flutter parsing, partial merge, explicit OFF, UNKNOWN, revision races, reconnect,
legacy mode, widget and golden tests. Run `./gradlew.bat :backend:test` at repo
root and `D:\flutter\bin\flutter analyze` and `D:\flutter\bin\flutter test`
from `mobile/`. Compare diagnostics against the recorded baseline.

### 6.1 Local verification and compatibility

- Deploy V65 and the compatible backend before installing the new app.
  `deviceId` and `machineStatus` are additive. Legacy and shadow decisions
  use version 0, with the previous bulb mapping and a 15-minute validity
  window from a timestamped battery observation. V65 does not invent an
  observation time for pre-migration rows. Until a new reading arrives the
  client shows no report. A pre-Phase-3 backend cannot supply the bulbs.
- Server-owned decisions use the persisted rule version and next input
  expiry. Revisions advance when the decision, ownership or deadline changes.
  Server-only changes are sent on the same authorized telemetry topic after
  commit without inventing a raw measurement timestamp. A status-only frame
  does not make a stale ACC, voltage or GSM reading fresh.
- The app uses binding, revision and server-supplied remaining validity
  instead of raw battery levels. A one-shot local timer expires the cached
  decision; when the application is suspended past expiry, the pending timer
  is serviced on resume. The first subscription and every reconnect refresh
  the REST snapshot, without periodic requests or new subscriptions.
  Old installed builds still decode raw levels; do not activate pilots until
  all viewers have compatible builds.
- Phase 3 hardening: V65 backfills binding time for existing bound devices
  and its insert trigger initializes newly created bound devices; reassignment
  continues to reset state. A replacement frame that cannot be ordered by
  binding time discards prior measurements, adopts the topic identity and
  reconciles once against authorized REST rather than retaining the old device.
  The socket keeps independent observation times for ACC, battery, voltage,
  raw charging and GSM, so voltage-only or status-only frames cannot refresh
  those measurements. Delayed older per-field frames are rejected. In legacy
  mode, an older, pre-binding or future-skewed battery observation cannot
  overwrite the stored battery, increment status_revision or publish a newer
  status; the rejected battery is omitted from the legacy telemetry frame so
  client merging preserves the newer value. Legacy voltage, GSM, raw charging,
  ACC and last-report writes use the same per-input ordering and populate the
  observation timestamps exposed through REST.

- Reload demonstration (isolated tests): 40%, 12 V, ACC ON yielded fault OFF
  and charging ON. A temporary version 2 file changed the fault condition
  from 20% to 40%; with no new reading the sweep published ON/ON and no
  notification. The Flutter widget test delivered the matching status-only
  frame to one already-mounted screen and confirmed both bulbs lit, the
  external battery stayed at 50%, and UNKNOWN superseded a delayed frame.
  The test-only mapping is not in the shipped example. These are paired
  backend and Flutter tests, not an installed phone connected to a live broker.
- Verification after Phase 3 hardening: 929 backend tests (21 isolated
  PostgreSQL), 606 Flutter tests including goldens, backend JAR, device gateway
  compilation and Android debug APK built. Analysis: 65 info-level diagnostics,
  no warnings or errors. No golden regeneration or publication. The default
  debug build uses the app's configured production URLs; for isolated trials
  supply API_BASE_URL and WS_BASE_URL via --dart-define.

**Stop:** show the same raw reading producing two different results after a
test configuration reload with the same app binary. Obtain Phase 4 approval.

## 7. Phase 4 - Verification on available infrastructure

**Required now:** demonstrate correctness and measure incremental cost on the
equipment available. No 10K simulator, cloud purchase or physical fleet needed.
Use isolated test data, local services and fake notification sinks. Never
generate synthetic load against production or real customer accounts.

| Check | Low-resource method | Evidence to retain |
|---|---|---|
| Decision coverage | Table-driven tests with injected clock | Expected vs actual results |
| End-to-end sequence | One simulated machine, local DB and queue, test client | State, incident, socket and mock delivery timeline |
| Isolation and races | Two tenants, several devices, concurrent duplicate packets | No cross-tenant updates, lost transitions or duplicate logical events |
| Small replay | Start with 10 simulated IDs; increase to 50-100 if comfortable | Same event mix before/after, runtime and resource deltas |
| Failure recovery | Invalid YAML, restart, late data, DB failure and retry | Last good rules, recovered state and no spurious pushes |
| Reload during traffic | Change test rule while replay continues | Version convergence, no stale overwrites or notification storm |

Use a small repeatable fixture rather than waiting for real minute intervals.
Replay at the consumer boundary first; this does not exercise TCP or prove
gateway capacity. Keep one actual broker-to-database integration case. Record
hardware, commit, fixture size, duration, offered/processed rates, p50/p95
processing time, database calls per packet, queue drain time, CPU and memory
where available. Compare legacy and new paths on the same setup. Investigate
unexplained regressions before rollout; do not extrapolate a supported fleet size.

### Required regression fixture

Assume fresh inputs except where explicitly expired. Blank fields mean omitted.

| Step | Battery | V | ACC | Fault / charging | Expected incident action |
|---|---|---|---|---|---|
| 1 | 100 | 12.4 | ON | OFF / OFF | Silent baseline |
| 2 | 20 | | | ON / OFF | Open once |
| 3 | 20 | | | ON / OFF | None |
| 4 | 0 | | | ON / ON | None |
| 5 | | | OFF | OFF / ON | Resolve silently |
| 6 | | 10.0 | ON | ON / ON | Open once |
| 7 | | 9.9 | | OFF / OFF | Resolve silently |
| 8 | | 10.0 | | ON / ON | Open once, voltage only |
| 9 | 40 | | OFF | OFF / ON | Resolve silently |
| 10 | 100 | | | OFF / OFF | None |

**Pass criteria:** correct outputs and three logical opens in the fixture;
no unsolicited charging events, extra mobile polling, per-packet configuration
I/O, cross-tenant exposure or unresolved correctness failures. Confirm queue
drains after the small replay. Record any unmeasured capacity risks explicitly.

### 7.1 Phase 4 implementation and verification record

The regression and measurement harnesses are test-only code. They use isolated
PostgreSQL schemas, synthetic organizations/machines/devices, loopback database
connections and no outbound notification delivery. They do not use production data,
production queues, customer devices or real push notifications.

**Required fixture:** `Phase4RegressionPostgresTest` executes the ten-step
sequence through the real canonical alert persistence path. The committed database
result is exactly three logical fence-fault openings, zero OPEN incidents at the
end, exactly three `ALERT_TRANSITION` outbox rows and zero non-fence-fault alert
payloads. Resolution remains silent and charging creates no outbox event. The
same decision sequence is also covered with mocked collaborators in
`MachineStatusPostgresTest` for precise invocation ordering.

**Correctness evidence:** isolated PostgreSQL tests cover delayed and duplicate
packets, pre-binding and future-skewed observations, independent voltage/ACC
updates, eight concurrent redeliveries producing one logical open, transaction
rollback and retry, restart-safe rule recovery, invalid or missing YAML fallback,
reload reconciliation, expiry, reassignment, sweep backlog and cross-tenant
binding rejection. Backend contract tests verify identical REST and STOMP status
snapshots, authorization behavior, committed-revision publication and legacy
compatibility. Flutter tests verify parsing, per-field freshness, binding and
revision ordering, reconnect reconciliation, clock-independent expiry, explicit
OFF/UNKNOWN handling, server-controlled bulbs, relay acknowledgement behavior,
existing external battery/ACC/GSM display, localization and golden layouts.

**Small consumer-boundary replay:** `Phase4PerformancePostgresTest` writes real
voltage, battery and GSM history rows and latest device state. Alert persistence
and unrelated alert-rule evaluation are mocked symmetrically in both modes, so
the measurement compares telemetry ingestion and state-write cost only. It is
sequential, single-threaded, local Windows/PostgreSQL evidence. It does not
include RabbitMQ transport, TCP parsing, real notification persistence, parallel
consumer scaling, production hardware or a live mobile client.

| Mode | Devices | Messages | Wall time | p50/message | p95/message | JDBC statements/message | Sequential messages/s |
|---|---:|---:|---:|---:|---:|---:|---:|
| Legacy | 10 | 100 | 30.739 s | 266.770 ms | 573.351 ms | 7.0 | 3.253 |
| Server | 10 | 100 | 4.551 s | 41.124 ms | 70.034 ms | 4.0 | 21.974 |
| Legacy | 50 | 500 | 128.501 s | 229.322 ms | 427.791 ms | 7.0 | 3.891 |
| Server | 50 | 500 | 20.814 s | 35.437 ms | 57.407 ms | 4.0 | 24.022 |

The server path used fewer JDBC statement executions per message in this fixture
because independent latest-state writes are combined behind one device lock and
one transaction. The local wall-clock difference is evidence of reduced write
amplification, not a fleet throughput guarantee. Statement counts are JDBC
prepared-statement creations counted at the consumer boundary. Treat throughput
as a lower-level single-thread measurement; parallel consumer capacity, queue
drain and production database behavior remain unmeasured.

The performance test is intentionally gated by both `BR05_TEST_PG_PORT` and
`BR05_PHASE4_PERF=true` so the expensive replay is not part of routine backend
regression runs. Its machine-generated evidence is written to
`backend/build/reports/phase4/phase4-measurement.json` when enabled.

**Final regression state:** routine backend verification executed 930 tests with zero
failures; the intentionally gated performance replay was the one skipped routine test
and passed separately. Twenty-two isolated PostgreSQL tests ran in the routine suite,
or 23 including the separately enabled replay. Flutter executed 606 tests with zero
failures. Analysis remained at the established baseline of 65 info-level diagnostics,
with no warnings or errors. Backend JAR, device-gateway compilation and Android debug
APK builds completed successfully; they are local artifacts, not production releases.

**Residual verification gaps:** a live broker-to-database integration test,
production-like concurrent consumer measurement, complete PostGIS migration
chain, real RabbitMQ recovery routing, physical BR05 reporting cadence and an
installed-phone end-to-end check remain pending. No 10K capacity claim is made.

### Optional later - 10K capacity exercise (not a release gate)

Follow [load and capacity plan](LOAD_TEST_AND_CAPACITY_PLAN.md) and
[command scaling plan](COMMAND_SCALING_IMPLEMENTATION_PLAN.md) when a separate
environment exists. Simulate device connections and app subscribers as distinct
workloads. Ramp gradually, include reconnect bursts, delayed packets and reload,
then verify recovery. At one relevant report per minute, 10,000 devices average
about 167 reports/s before other traffic. This is not equivalent to 10,000
concurrent app users or 10,000 TCP sessions. A rate-only replay is useful for
profiling, not a capacity certification. Mark this exercise **deferred**, not
passed, until measured. Revisit before major fleet expansion or if queue lag,
DB pool pressure or processing latency approaches operational limits.

**Stop:** share the small-run evidence and residual risks. Ask for explicit
approval for the production pilot; optional testing does not block that request.

## 8. Phase 5 - Controlled release and rollback

1. Confirm the target commit and CI triggers. Do not push intermediate work
   to an auto-deploying branch. Verify configuration permissions, backup,
   migration compatibility, health checks and a compatible rollback artifact.
2. Release backend in legacy mode with additive API fields. Verify existing
   behavior and compare shadow output without changing customer alerts.
3. Distribute the compatible app. Old builds such as APK 140 still calculate
   local percentages. Confirm affected users have upgraded or keep those
   machines on legacy behavior. Check all viewers of shared machines.
4. With approval, enable server rules for one designated bench machine only
   (candidate IMEI `866221070993790`; confirm binding and authorization first).
   Use a backend rollout allowlist, not per-customer rule editing. Verify
   ACC-only, voltage-only, 20%, 40%, 0% and normal cases against actual inputs.
   Use fixtures for boundaries not safely reproducible on hardware. Check
   machine-scoped incidents, REST, socket, bulbs and delivery evidence separately.
5. Demonstrate validated reload and rollback in isolation, not by editing global
   live thresholds for a test. Review error rate, queue lag, DB pressure, stale
   statuses, version mismatch and unexpected incident volume against baseline.
6. Stop for owner approval before widening beyond the pilot. Expand in small
   cohorts with observation between steps. Pause if results diverge or latency
   grows. Record rollout scope, app adoption, active checksum and rollback owner.

**Rollback:** stop expansion. For a mapping error, restore the last good content
as a higher version and reconcile silently. For a processing defect, switch the
affected cohort back to legacy decisions on the compatible backend; ensure only
one incident writer remains. Verify both app generations, current incidents,
queue recovery and service health. Do not remove applied Flyway files, drop
columns, rewrite history or blindly deploy an older API without status fields.

### 8.1 Phase 5 preparation evidence and release constraints

Local preparation established these facts:

- `.github/workflows/deploy-production.yml` triggers on a push to `main`, a
  published release or manual dispatch. It builds both JARs with tests skipped,
  copies them directly over `/opt/yantrago/backend/app.jar` and
  `/opt/yantrago/gateway/app.jar`, restarts both services and waits for backend
  health. The only in-workflow approval gate is `environment: production`.
  Required reviewers for that environment must be verified in GitHub settings
  before any release push. The workflow itself does not back up the previous
  JARs; manual backup before approving deployment is therefore mandatory.
- `.github/workflows/build-apk.yml` triggers on a push to `main` when mobile
  paths change and immediately creates a public, non-draft APK release. It is
  not protected by the production environment. `build-aab.yml` is tag/manual.
  The backend and mobile release pushes must therefore remain separate steps.
- The owner chose to retain these automatic triggers rather than harden or
  disable the workflows. The compensating controls in section 8.2 are mandatory,
  not optional.
- The checked-in backend configuration has no `machine-status.*` entries. The
  conditional beans are absent in that state, so the first additive backend
  deployment preserves the legacy consumer path. Shadow mode requires explicit
  server configuration and a backend restart.
- The production systemd unit uses `ProtectSystem=strict` with write access to
  `/opt/yantrago/backend` and logs, not `/var/lib/yantrago` or
  `/opt/yantrago/config`. The rules backup path must therefore be
  `/opt/yantrago/backend/machine-status-rules.last-good`. The rules file itself
  belongs in read-only service configuration at
  `/opt/yantrago/config/machine-status-rules.yml`.
- `docs/machine-status-rules.example.yml` passed
  `./gradlew.bat :backend:validateMachineStatusRules --args=docs/machine-status-rules.example.yml`.
  Its SHA-256 is `450a90997f75957cda1f4e80271c7d0362f412049fe88618ae92b9f51bba0dad`.
- `database/migrations/V65__br05_derived_status.sql` and the backend classpath
  copy match exactly; source SHA-256 is
  `b414942d747117e23637bd4119346e44569f7ea31853181686d8c5a70853a758`.
- `FlywayMigrationChainPostgresTest` now contains the full clean-install and
  V64-to-V65 verification harness. On this Windows machine both tests are
  skipped because Application Control blocks `postgis-3.dll`; this remains a
  production-release gate. Its independent rollback-compatibility probe passed:
  Flyway's default `*:future` behavior allows a previous artifact to boot when
  an additive later migration is already applied. Do not override
  `spring.flyway.ignore-migration-patterns` in production.
- The complete backend suite was rerun after adding the Phase 5 harness:
  934 tests were discovered, 931 passed, none failed or errored, and three were
  intentionally skipped (two blocked by local PostGIS policy plus the expensive
  separately gated Phase 4 performance replay). Flutter files were unchanged in
  Phase 5; the Phase 4 result remains 606 Flutter tests passed.
- RabbitMQ and Erlang are not installed locally. Live broker routing, queue
  durability, publisher confirms and malformed-message behavior remain server
  verification gates. The existing durable telemetry queue arguments are
  intentionally unchanged because RabbitMQ cannot alter queue arguments in
  place; listener processing failures are manually parked in the separate
  durable recovery queue. Bytes that fail deserialization before listener
  invocation therefore still require explicit live-broker verification and an
  operational decision rather than being assumed recoverable.
- `release-artifacts/` contains local binary release artifacts. They are not
  source inputs and must not be committed merely because they are untracked.

### 8.2 Production execution runbook (approval required at every gate)

#### Gate 0 — release candidate, backups and baseline

1. Finish and record the complete local verification suite. The deployment
   workflow skips tests, so a green pull-request CI run or equivalent local
   evidence is mandatory before release.
2. Keep the first release push backend-only: backend, shared module, database
   migration and documentation. Do not include mobile paths in that push;
   otherwise the public APK workflow starts immediately.
3. Confirm the GitHub `production` environment has required reviewers. If it
   does not, a push to `main` can deploy without an approval pause. The same
   push also starts the staging deployment workflow; use that staging run as
   the pre-production migration/RabbitMQ rehearsal before approving production.
4. On the server, record the baseline and create backups before approving the
   deployment job:

```bash
ts=$(date +%Y%m%d%H%M%S)
sudo cp -a /opt/yantrago/backend/app.jar \
  "/opt/yantrago/backups/backend-prebr05-${ts}.jar"
sudo cp -a /opt/yantrago/gateway/app.jar \
  "/opt/yantrago/backups/gateway-prebr05-${ts}.jar"
set -o pipefail
sudo -u postgres pg_dump -Fc yantrago | \
  sudo tee "/opt/yantrago/backups/yantrago-pre-v65-${ts}.dump" >/dev/null
sudo test -s "/opt/yantrago/backups/yantrago-pre-v65-${ts}.dump"
sudo pg_restore --list "/opt/yantrago/backups/yantrago-pre-v65-${ts}.dump" >/dev/null
```

Copy the database dump and relevant backup manifest off the server. Also record:

```sql
SELECT version, checksum, success, installed_on
FROM flyway_schema_history
ORDER BY installed_rank DESC LIMIT 5;
SELECT postgis_version();
```

Record the current RabbitMQ queue depths and consumers:

```bash
sudo rabbitmqctl list_queues -p yantrago name durable messages consumers
```

#### Gate 1 — additive backend deploy, machine-status processing disabled

1. Push or merge only the backend release candidate. Do not approve the
   production environment job yet. First let the staging deployment finish and
   verify the real Linux/PostGIS V64 → V65 boot migration, service health,
   RabbitMQ connectivity and queue declarations there. If staging fails, stop;
   production approval is forbidden until the cause is fixed or the release is
   abandoned.
2. On staging, publish one synthetic telemetry message for a disposable test
   device through the real telemetry exchange, then verify broker-to-database
   persistence, latest-state update, publisher/consumer behavior and queue drain.
   Verify that a processing failure is parked in the durable telemetry recovery
   queue when shadow mode is enabled later. Do not use a real customer machine
   for this test.
3. Complete the production backups in Gate 0 while production approval is still
   pending. Approve the production environment job only after staging evidence
   and backups are satisfactory.
4. Verify both production services and backend health:

```bash
systemctl is-active yantrago-backend yantrago-gateway
curl -fsS http://localhost:8080/actuator/health
sudo journalctl -u yantrago-backend -n 100 --no-pager
```

5. Verify migration V65 exactly once and successfully:

```sql
SELECT version, checksum, success, installed_on
FROM flyway_schema_history
WHERE version IN ('64', '65')
ORDER BY installed_rank;
```

Confirm the new device columns and both BR05 triggers exist. Existing rows must
remain `status_server_owned=false` and `status_rules_version=0` until fresh
shadow processing intentionally changes them.
6. Perform read-only smoke checks with an existing installed app: login,
   machine list, machine details, telemetry/location display and notification
   list. Do not activate any machine-status configuration in this gate.
7. If startup or migration fails, stop the release. Restore the backed-up
   backend artifact with the documented rollback script/manual artifact restore.
   Do not drop columns, delete V65, edit Flyway history or restore the database
   without a separate explicit owner decision.

#### Gate 2 — shadow mode with legacy ownership

This gate exercises the new consumer path while preserving legacy decisions for
every machine. It is required before pilot activation; deploying the code with
processing disabled alone does not verify the new pipeline. Perform it on
staging first, including the real-broker synthetic telemetry check. Repeat it on
production only after the staging shadow evidence is acceptable.

1. Validate the exact rules content locally, copy it to the target server and install it:

```bash
sudo install -o yantrago -g yantrago -m 0600 /tmp/machine-status-rules.yml \
  /opt/yantrago/config/machine-status-rules.yml
sudo sha256sum /opt/yantrago/config/machine-status-rules.yml
```

The checksum must match the validated source.
2. Add this top-level configuration to `/opt/yantrago/config/application-prod.yml`
   without changing or printing secrets. Omit `server-machines` entirely in
   shadow mode:

```yaml
machine-status:
  processing-enabled: true
  rules-file: /opt/yantrago/config/machine-status-rules.yml
  backup-file: /opt/yantrago/backend/machine-status-rules.last-good
```

3. Restart only the backend and verify rule activation, service health and the
   telemetry recovery queue:

```bash
sudo systemctl restart yantrago-backend
sudo journalctl -u yantrago-backend -n 150 --no-pager | grep -E 'BR05 rules|ERROR'
sudo rabbitmqctl list_queues -p yantrago name durable messages consumers | grep telemetry
```

4. After fresh telemetry arrives, inspect representative rows:

```sql
SELECT imei, machine_id, battery_pct, voltage, ignition_on,
       status_fault, status_charging, status_rules_version,
       status_server_owned, status_revision,
       battery_observed_at, voltage_observed_at, status_evaluated_at
FROM devices
WHERE machine_id IS NOT NULL
ORDER BY status_evaluated_at DESC NULLS LAST
LIMIT 20;
```

Expected shadow result: `status_rules_version=0` and
`status_server_owned=false`; legacy hardcoded bulb semantics and the legacy
incident writer remain in control. Investigate any queue growth, repeated
processing errors, unexpected incidents or missing observation timestamps.
5. Shadow rollback: set `machine-status.processing-enabled: false` (or remove
   the block), restart the backend, verify service health and the legacy
   consumer path. The rules file may remain unused on disk.

#### Gate 3 — compatible mobile release and installed-phone verification

1. Start this gate only after shadow mode is stable. Push or merge the mobile
   release separately. Because the retained APK workflow is automatic and
   public, record the created `android-apk-<run>` release and build number.
2. Install the compatible APK on at least one test phone. Verify REST and
   WebSocket behavior, reconnect, expiry, reassignment handling and the absence
   of local percentage overrides. Confirm old backends/legacy shadow mode remain
   usable.
3. Identify the pilot machine and every viewer before activation:

```sql
SELECT m.id AS machine_uuid, m.name, m.serial_number,
       o.id AS organization_uuid, o.name AS organization_name,
       d.id AS device_uuid, d.imei, d.status_server_owned
FROM devices d
JOIN machines m ON m.id = d.machine_id
JOIN organizations o ON o.id = m.organization_id
WHERE d.imei = '866221070993790';

SELECT u.id AS user_uuid, u.email, u.phone, u.full_name, c.name AS customer_name
FROM machine_assignments ma
JOIN customers c ON c.id = ma.customer_id
LEFT JOIN users u ON u.id = c.user_id
WHERE ma.machine_id = '<machine_uuid>'
  AND ma.unassigned_at IS NULL;
```

Do not activate if the machine binding is ambiguous, the machine is not the
intended bench machine, or any viewer still relies on an incompatible build.

#### Gate 4 — one-machine pilot activation

1. Set `machine-status.server-machines` to the pilot machine UUID (not the IMEI
   and not the device UUID) in the existing `machine-status` block of
   `application-prod.yml`. The complete block must still be:

```yaml
machine-status:
  processing-enabled: true
  rules-file: /opt/yantrago/config/machine-status-rules.yml
  backup-file: /opt/yantrago/backend/machine-status-rules.last-good
  server-machines: <machine_uuid>
```

2. Restart only the backend. Wait for fresh battery/voltage/ACC observations;
   migration-time raw values are not trustworthy baselines.
3. Verify the device row and incident/outbox evidence separately:

```sql
SELECT status_fault, status_charging, status_rules_version,
       status_server_owned, status_revision, status_evaluated_at,
       status_next_expiry, battery_observed_at, voltage_observed_at
FROM devices
WHERE machine_id = '<machine_uuid>';

SELECT id, incident_state, triggered_at, resolved_at, message
FROM alerts
WHERE machine_id = '<machine_uuid>' AND alert_type = 'FENCE_FAULT'
ORDER BY triggered_at DESC LIMIT 10;

SELECT event_type, created_at, published_at, publish_attempts
FROM event_outbox
ORDER BY created_at DESC LIMIT 20;
```

4. Compare REST, WebSocket and the installed phone for actual ACC-only,
   voltage-only, 20%, 40%, 0% and normal cases when those inputs are safely
   observable. Use fixtures for unsafe physical boundary cases. Charging must be
   display-only; no charging notification or outbox transition is allowed.
5. Monitor queue depth, telemetry DLQ count, reconciliation lag, backend errors,
   incident volume and stale statuses. Stop expansion and reassess if any
   unexpected behavior appears.

#### Gate 5 — hold, expand or roll back

Do not widen beyond the pilot without explicit owner approval. Expansion means
adding machine UUIDs in small cohorts, restarting the backend and observing
between steps. Record rollout scope, app adoption, active rule version/checksum,
incidents, queue health and rollback owner.

Rollback procedures:

- **Mapping error:** publish corrected content as a higher YAML version after
  validation. Never reuse or decrease the active version. The 30-second reload
  loop activates it without a backend restart; reconciliation must remain
  silent unless fresh telemetry confirms a genuine transition.
- **Pilot rollback:** remove the machine UUID from `server-machines` and restart
  the backend. Wait for a fresh relevant input and verify
  `status_server_owned=false`; the legacy writer must be the only writer before
  further expansion.
- **Processing defect:** set `machine-status.processing-enabled: false` and
  restart the backend. Inspect open pilot incidents and queue state before
  resuming any rollout. Do not edit incident rows unless a separate owner-
  approved recovery plan requires it.
- **Artifact rollback:** restore the pre-BR05 backend JAR backup. The additive
  V65 migration remains in place; never remove applied migration files or drop
  columns. The local rollback-compatibility probe supports this design, but the
  first production rollback rehearsal still requires owner approval and health
  verification.
- **Mobile rollback:** direct affected viewers to the prior compatible APK/build
  and communicate clearly. Do not rewrite or delete release history as part of
  incident response.

### 8.3 Explicit approval matrix

The following actions remain forbidden until the owner approves that specific
action. Preparation, local tests and documentation are not a substitute for
these approvals:

| Action | Production impact | Current state |
|---|---|---|
| Push any release branch or commit to GitHub | Creates CI-visible release candidate; pushing directly to `main` also starts deploy workflows | Not performed |
| Merge/push the backend candidate to `main` | Starts staging and production deployment workflows; production can proceed only through its environment gate | Not approved |
| Approve the staging deployment if its environment requires approval | Deploys the release candidate to staging infrastructure | Not approved |
| Approve the production deployment environment job | Applies Flyway V65 and restarts production backend/gateway | Not approved |
| SSH to staging/production for backups, SQL inspection, configuration edits, service restarts or broker checks | Direct server access and possible production impact | Not approved/performed |
| Publish synthetic telemetry through a real staging broker | Writes controlled test data to staging only | Not approved/performed |
| Merge/push mobile changes to `main` | Creates a public APK release because mobile paths changed | Not approved |
| Install/distribute the compatible APK beyond a local test phone | Changes viewer behavior once server-owned decisions exist | Not approved |
| Add the pilot machine UUID to production `server-machines` and restart backend | Activates server-owned BR05 decisions for one real machine | Not approved |
| Physically manipulate or closely exercise the bench machine | Real hardware/customer operational impact | Not approved |
| Add expansion cohorts, perform artifact rollback, restore a database backup or edit incident data | Broader production or recovery impact | Not approved |

No production migration, deployment, service restart, GitHub push, public mobile
release, pilot activation or database modification has occurred during Phase 5
preparation.

## 9. Legacy code cleanup and retirement (mandatory Phase 5 exit gate)

After compatible client adoption and owner approval, retire the old Java
percentage comparison, temporary shadow/rollout switches and duplicate alert
writers. Replace obsolete Dart decoding tests and catalog text; retain regression
coverage for raw telemetry, ACC, widgets, incident deduplication and history.
Search for leftover hardcoded mappings outside fixtures. Preserve applied
migrations including V64 and historical records. Never delete customer data.

Keep the old mapping as a tested configuration, not a second implementation:
both rules with `require-acc-on: false`, fault `[0, 20, 40]`, charging `[0, 60]`,
no voltage conditions. Verify all seven levels with the same evaluator. After
retirement, roll back mappings by publishing that configuration under a higher
version; a software defect still needs a compatible artifact. Verify a single
incident writer and a single server decision for REST, WebSocket and Flutter.

**Final sign-off:** record the tests actually run, deferred 10K test, device
evidence, deployment version, config checksum and owner acceptance. Future
configuration changes follow dry-run, impact review, authorized publish,
version verification and rollback checks without rebuilding the app.

# Command Path Scaling — Implementation Plan

Target: the ON/OFF command path and device connectivity must work correctly
for **10,000 users / 10,000 connected devices**, on code that is correct
before the server is upgraded.

This plan covers code changes only. Server size, nginx, PostgreSQL and
systemd limits are listed in [Infrastructure checklist](#infrastructure-checklist-not-code)
and are done with the server upgrade.

Rules that apply to every phase (from `AGENTS.md`):

- Rule 20: one phase at a time. After each phase: stop, report, wait for
  approval before the next.
- Rule 5: a command is never treated as successful before the device
  acknowledges.
- Rule 6: every command and attempt stays auditable.
- Rules 13 and 16: protocol parsing code (ConcoxV5, JT808) is not rewritten.
- Rule 17: RabbitMQ message contracts live in `shared/`.
- Schema changes are Flyway migrations in `database/migrations/`
  (latest today: `V56`).

---

## 1. Current state (measured)

Read from the code and the production server. Nothing here was load-tested.

| Item | Value today | Source |
|---|---|---|
| Devices / machines / users | 16 / 17 / 22 | production DB |
| Server | 1 vCPU, 951 MB RAM, 721 MB swap in use | `nproc`, `free` |
| JVM heap, each service | 256 MB | systemd unit |
| Thread cap per service | 953 (`TasksMax`) | systemd |
| Device connections per protocol | 200, one thread each | `ConcoxV5TcpServer`, `FencingTcpServer`, `JT808TcpServer` (`tcp.server.max-connections:200`) |
| Command queue consumer | 1 thread | `CommandConsumer` (default listener concurrency) |
| Command result consumer | 1 thread, 3 messages per command | `CommandResultConsumer` |
| DB pool (prod) | 20 | `application-prod.yml` |
| Per-user API limit | 60 requests/minute | `PostAuthRateLimitFilter` |
| Commands stuck non-terminal > 10 min | 614 (392 ACK, 131 SENT, 91 PENDING) | production DB |
| Messages in `command.result.dlq` | 45 | RabbitMQ |
| Push notifications per ON press | 2 ("Command Acknowledged", "Machine Turned On") | production `notification_inbox`, `push_delivery_jobs` |
| Push notifications per OFF press | 3 on most presses (the two above plus "External Power Cut" 11–17 s later) | same |

### Problems this plan fixes

| # | Problem | Where | Phase |
|---|---|---|---|
| P1 | No timeout: an unanswered command stays open forever | backend has no job that moves a command to `TIMEOUT` | 1 |
| P2 | A result arriving for a finished command throws and is dead-lettered | `CommandService.transitionCommand` → `validateTransition` | 1 |
| P3 | Only one pending command is remembered per device; a second one overwrites the first | `PendingCommandRegistry.register` | 2 |
| P4 | The reply can arrive before the pending entry is registered | `CommandDispatchService.dispatchCommand` (registers after the socket write) | 2 |
| P5 | App polls every 2 s for up to 60 s per command, even when the live channel is connected | `CommandNotifier._followUntilTerminal` | 3 |
| P6 | Up to three refreshes per command (socket, poll, page listeners) | `command_socket_provider.dart`, `command_provider.dart`, `machine_action_pills.dart`, `machine_detail_page.dart` | 3 |
| P7 | Three result messages per command, each in two transactions with repeated saves | `CommandResultService` (gateway), `CommandResultConsumer`, `CommandService.recordAttempt` | 4 |
| P8 | A hung device socket blocks all commands behind it (no write timeout) | `DeviceConnectionRegistry.sendCommand`, called on the single consumer thread | 5 |
| P9 | Hex dump of every packet is built even when debug logging is off; gateway TCP logging is `DEBUG` by default | `ConcoxV5TcpServer.handleClient`, gateway `application.yml` | 5 |
| P10 | One thread per device; cannot reach 10,000 devices | all three TCP servers | 6 |
| P11 | Two to three push notifications per ON/OFF press | `CommandResultConsumer.generateCommandNotification` (ACK case), device alarm `0x0F` in `DeviceEventConsumer` | 0A |
| P12 | A stale heartbeat can overwrite a command-confirmed `relay_state` (upsert is unconditional) | `TelemetryConsumer.updateRelayState` | 4 |
| P13 | A late reply to an earlier command is credited to the currently pending one (correlation is by IMEI only) | `PendingCommandRegistry` + `CommandResultService` | 1 |
| P14 | The app's follow window (timeout + 15 s) barely covers worst-case timeout detection (timeout + sweep interval) | `CommandNotifier` | 3 |
| P15 | `clearPending()` is dead code — the described safety timeout does not exist | `CommandNotifier` | 3 |
| P16 | Audit log writes fail ~78×/day: composite key `(id, created_at)` is set in `@PrePersist`, which Hibernate forbids — audit entries silently lost, and it historically killed command results (P0 findings §3.1) | `AuditLog.onCreate`, `AuditLogService.persistAuditLog` | 1 (decision D10) |
| P17 | `/actuator/health` permanently DOWN: push health indicator counts all-time failed jobs (130 dead-token `NotRegistered` rows) instead of recent ones — cannot signal real problems | `NotificationHealthIndicators.PushDeliveryHealthIndicator` | 1 (small) |

### Not yet verified (Phase 0 answers these)

- Why 392 commands stopped at `ACK` and 91 at `PENDING`.
- What the 45 dead-lettered result messages are.
- Cost per heartbeat in `TelemetryConsumer` (10,000 devices is about 170
  heartbeats per second on one consumer thread).
- Whether the admin web also sends ON/OFF commands.
- Whether the "External Power Cut" alarm after an OFF command is a side
  effect of the relay switching or a real power event. It appeared after
  3 of 4 OFF commands in the production sample. This is a hardware
  question; Phase 0A only stops its notification.

---

## 2. Phase overview

| Phase | Name | Services | Size | Depends on |
|---|---|---|---|---|
| 0A | One push per command (do first) | backend | Small | – |
| 0 | Diagnosis and baseline | none (read-only) | Small | – |
| 1 | Command timeout | backend, gateway, DB | Medium | 0 |
| 2 | One command per machine | backend, gateway, mobile, DB | Medium | 1 |
| 3 | Lighter app polling, single refresh | mobile | Medium | 1 |
| 4 | Faster result processing | backend, gateway | Medium | 1 |
| 5 | Gateway dispatch resilience | gateway | Medium | 2 |
| 6 | Non-blocking device connections (Netty) | gateway | Major | 5 |
| 7 | Load test and capacity sign-off | simulator, CI | Medium | 1–6 |

Phase 0A is independent of the others and is done first. Phases 1–3 are
useful at today's size. Phase 6 is the only one that changes how every
device connects.

Each phase section has: goal, changes, tests, acceptance criteria, rollout,
and an implementation prompt that can be given to the coding agent as-is.

---

## 3. Phase 0 findings (measured 2026-12-07)

Read-only diagnosis on production. No code, data or configuration was changed.

### 3.1 Why the 614 commands are stuck

All 614 open rows (`ACK` 392, `SENT` 131, `PENDING` 91) are `USER` source
with empty `last_error`, spread over 9 machines. Distribution by month:

| Status | 2026-09 | 2026-10 | 2026-11 | 2026-12 |
|---|---|---|---|---|
| ACK | 361 | 0 | 31 | 0 |
| PENDING | 91 | 0 | 0 | 0 |
| SENT | 72 | 26 | 30 | 3 |

**All 614 were created before the 2026-12-06 fix** (commit `750a6f6`, deployed
12:00 UTC). Since that deploy: **63 commands created, 63 reached a terminal
status (DONE)** — zero new stuck rows. The disease is already cured; only the
historical residue remains for the Phase 1 backfill (decision D1).

Two distinct root causes identified:

**Cause A — `SENT → DONE` race (killed 32 commands).** The state machine
rejects `SENT → DONE` as invalid (DONE may only follow ACK). But the gateway
publishes SENT when the bytes hit the socket and DONE when the reply arrives
— and RabbitMQ does not guarantee the backend processes them in that order.
When DONE is consumed first, `validateTransition` throws
`IllegalStateException`, the listener container rejects the message, and it
lands in the DLQ. 32 occurrences in the last 30 days of logs; none since the
December fix (which publishes ACK before DONE, narrowing the race window but
not eliminating it — Phase 4 must handle out-of-order results explicitly).
The September PENDING/ACK concentration matches the rollout of the result
pipeline itself (`3185be1` ACK publish fix Sept 15, `3d9b9fc` DONE publish
Sept 23): September commands never had a working DONE path at all.

**Cause B — audit log persistence bug (killed 12 commands, still live).**
`AuditLog` uses a composite key `(id, created_at)` where `created_at` is set
in `@PrePersist`. Hibernate captures the entity key *before* `@PrePersist`
runs, so when the key materializes the persistence context sees a *different*
key and throws `JpaSystemException: identifier of an instance of
AuditLog was altered`. When this happened inside the command-result
transaction, the whole result processing rolled back and the message was
rejected to the DLQ. **This bug is still firing today: 78 occurrences on
2026-12-07, silently dropping audit entries** (25 COMMAND_ISSUE, 7
TOKEN_REFRESH, 5 LOGIN, 2 LOGOUT lost in one day). It no longer kills
commands because audit persistence is now decoupled, but it violates rule 6
(every command must be auditable). Needs its own fix — simplest is setting
`id` and `createdAt` in the constructor/factory instead of `@PrePersist`, or
dropping the composite key. **Added as problem P16.**

### 3.2 Dead-letter queue contents

45 messages in `yantrago.command.result.dlq`, all `rejected` from
`yantrago.command.result.queue` (consumer exception, not TTL). Composition:
42 DONE, 2 ACK, 1 SENT. Deaths cluster Sept 15–24 (pipeline bring-up) and
Nov 2–30 (the two causes above); **zero new deaths since Nov 30**. The
corresponding machine_commands rows: 41 are still stuck in ACK, 2 TIMEOUT,
1 PENDING — confirming these messages are the missing completions.
Replaying them after Phase 1 (which makes the consumer tolerant) would move
41 of the 614 stuck rows to DONE with real device-confirmed data — a better
backfill than blanket-closing everything. **This changes the D9
recommendation: replay, don't discard.**

### 3.3 Reply timing baseline (decides the Phase 1 timeout)

489 commands in 30 days of gateway logs; 458 matched ACK replies:

| Metric | Value |
|---|---|
| median | **0.9 s** |
| p90 | 1.7 s |
| p95 | **2.3 s** |
| p99 | 18.8 s |
| max | 31.1 s |
| under 5 s | 97% |
| over 60 s | **0%** |

**A 60-second timeout is correct, possibly generous.** No reply in 30 days
took longer than 31.1 s. 60 s covers ~2× the observed maximum; going lower
(e.g. 45 s) would still cover every observed reply. Recommend keeping 60 s
as planned — the cost of waiting is small, the cost of a false timeout is a
user retrying against a machine that actually switched.

### 3.4 Concurrent commands per machine (Phase 2 input)

4,447 command pairs on the same machine within 60 seconds of each other;
1,203 within 10 seconds. These are mostly users double-pressing or pressing
ON right after OFF. **Yes, concurrent open commands are common in
production** — Phase 2 (one command per machine) is justified by real
behavior, not theory.

### 3.5 Telemetry cost

Per-message processing time is not measurable: neither consumer logs timing
and no metrics exist (gap — worth adding a timer in Phase 4). Volume is
trivially small today: ~390 device events/day, ~1 per minute average, peak
4/minute — processing cost is irrelevant at 16 devices and only matters at
10K scale, where Phase 7 measures it for real.

### 3.6 Admin web

`useSendCommand()` exists in `admin-web/src/hooks/use-machines.ts` but is
**never imported by any page** — dead code. Admin web does not send commands
in practice. All command traffic is the mobile app.

### 3.7 "External Power Cut" correlation

13 EPC inbox items all-time. 6 followed an OFF command within 90 seconds
(typically 14–21 s after — consistent with the relay-cut side effect).
**7 occurred with no close preceding OFF** — i.e. about half are *not*
explained by the relay. Those are either real power interruptions or
device-side noise. This doesn't change the Phase 0A decision (already
shipped: no user notification), but it means the alarm still carries
information for admins; keeping it in the admin alerts page was correct.

### 3.8 Push failure noise (health check)

All 130 failed push jobs are `NotRegistered` — dead FCM tokens (app
uninstalled, token rotated, old phones). Zero failures after the Dec 7
deploy. This is normal wear, but because the health indicator counts
**all-time** failures (threshold 100), `/actuator/health` is stuck at DOWN
and cannot signal real new problems. Fix: count only recent failures
(e.g. last hour) and/or prune old FAILED rows. **Added as problem P17.**
Also confirmed: health-details require authorization (401 unauthenticated)
— no information leak.

### 3.9 Bonus measurements (for Phases 3/6/7)

- **WebSocket churn is the loudest signal in nginx**: 6,711 of 8,773
  requests yesterday (76%) were `/ws` handshakes — apps reconnect
  constantly. REST polling is modest (199 machine-detail, 141 telemetry,
  94 list calls/day across ~22 users). Per-user REST load is small; the
  connection lifecycle is what needs sizing at 10K users (G4).
- Only 31 days of logs retained — the timing baseline can't reach further
  back, which was sufficient.

### Items that could not be determined

- Exact per-message processing time in telemetry consumers (no timing
  instrumentation exists). Mitigation: volume is 4 orders of magnitude
  below anything that matters; Phase 4 adds a timer, Phase 7 measures.
- Why 3 SENT rows exist in the first days of December before the fix —
  consistent with the pre-fix race window, no separate cause found.

---

## Phase 0A — One push per command

> **Status: implemented and tested locally (backend test suite green, 2026-12-06).
> Not yet committed, not yet deployed.**

**Goal:** each ON/OFF press produces exactly one notification: the success
message after the device confirms, or the failure message. The
"External Power Cut" alarm produces no notification at all. Decided by the
owner; see D3, D6 and D7.

### Behaviour after this phase

| Event | In-app notification list | Push |
|---|---|---|
| Device acknowledged the command (`COMMAND_ACK`) | no | no |
| Command completed (`MACHINE_ON` / `MACHINE_OFF`) | yes | yes |
| Command failed or timed out (`COMMAND_FAILED`) | yes | yes |
| Device alarm "External Power Cut" (`EXTERNAL_POWER_CUT`) | **no** | **no** |

What is kept:

- The acknowledgement is still recorded in `machine_commands` and
  `command_attempts` (rule 6). Only its notification is removed.
- The "External Power Cut" alarm is still stored as an alert record, so it
  remains visible to administrators in the admin web alerts page and
  dashboard. Only the user-facing notification (list item and push) stops.
- Notification items created before this change stay in users' lists
  (production has 12 "External Power Cut" items today). Deleting them is a
  data change and is not part of this phase unless the owner asks for it.

### Design

- **`COMMAND_ACK`:** `CommandResultConsumer.generateCommandNotification`
  stops writing an outbox event for status `ACK` (it joins the statuses
  that produce no notification). The `DONE` fallback that maps an unknown
  command type to `COMMAND_ACK` is replaced so nothing emits that type.
- **`EXTERNAL_POWER_CUT`:** use the existing switch service,
  `NotificationFeatureSwitches`. `NotificationEventConsumer` already skips
  both the list item and the push when `isEventFamilyEnabled` returns
  false, and keeps processing the alert record. Today the switch is only
  an allow-list (`notification.event-families.enabled`); using it would
  mean listing every other type in configuration, and any new type would
  be silently switched off. Add a deny-list next to it:
  `notification.event-families.disabled`, default `EXTERNAL_POWER_CUT` in
  `application.yml`. A type on the deny-list is disabled regardless of the
  allow-list. Re-enabling later is a configuration change, not a code
  change.
- **Catalog** (`NotificationPreferenceService`): remove the `COMMAND_ACK`
  and `EXTERNAL_POWER_CUT` entries so the app's notification settings do
  not offer switches for notifications that are never sent.
- **Leftovers:** `COMMAND_ACK` is also named in
  `NotificationFeatureSwitches`, `NotificationStormProtection`, the
  notification templates (V36, V40), tests, the mobile app and possibly
  admin web. Remove it from Java sets and comments where it is no longer
  produced. Leave the template rows and old list items in the database:
  existing items in users' lists must still render. No migration.
- **Mobile / admin web:** no change expected. The app keeps its labels and
  icons for both types so old list items still display. Verify that
  nothing depends on receiving a `COMMAND_ACK` push (for example a push
  handler that refreshes the machine on that type).

### Files

| File | Change |
|---|---|
| `backend/.../queue/CommandResultConsumer.java` | no notification for `ACK` |
| `backend/.../service/NotificationFeatureSwitches.java` | deny-list; remove the unused `COMMAND_ACK` |
| `backend/src/main/resources/application.yml` | `notification.event-families.disabled: EXTERNAL_POWER_CUT` |
| `backend/.../service/NotificationPreferenceService.java` | catalog entries |
| `backend/.../service/NotificationStormProtection.java` | remove the unused `COMMAND_ACK` |

### Tests

- `ACK` result: no outbox row. `DONE` result: one outbox row
  (`MACHINE_ON`/`MACHINE_OFF`). `FAILED`/`TIMEOUT`: one row
  (`COMMAND_FAILED`).
- Switches: a type on the deny-list is disabled; it stays disabled when it
  is also on the allow-list; other types are unaffected; an empty
  deny-list disables nothing.
- `EXTERNAL_POWER_CUT` event: no list item, no push job, alert record
  still processed.
- Another alarm type (for example `EXTERNAL_POWER_LOW`): list item and
  push job still created.
- Catalog lists neither `COMMAND_ACK` nor `EXTERNAL_POWER_CUT`.

### Acceptance

- On production, one ON and one OFF press each create one list item and
  one push job per registered phone.
- No "External Power Cut" list item or push follows the OFF; the alarm
  still appears in the admin web alerts page.

### Rollout

Backend only. No migration. Check that the production configuration file
does not override the new key. Rollback: previous backend JAR.

**Implementation prompt**

```text
Implement Phase 0A (One push per command) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Backend only, Small change.
Follow AGENTS.md.

Before coding, read CommandResultConsumer.generateCommandNotification,
NotificationEventConsumer (family switch check, inbox creation, push
enqueue), NotificationFeatureSwitches, NotificationPreferenceService
(event catalog) and NotificationStormProtection. Search mobile/lib,
admin-web/src and backend/src/test for COMMAND_ACK and EXTERNAL_POWER_CUT.

Build:
1. CommandResultConsumer: status ACK produces no notification. Remove the
   DONE fallback that emits COMMAND_ACK; a DONE for an unknown command
   type produces no notification and is logged.
2. NotificationFeatureSwitches: add a deny-list read from
   notification.event-families.disabled (comma-separated, default empty in
   code). isEventFamilyEnabled returns false for a type on the deny-list
   even if the allow-list contains it. Log the deny-list at startup with
   the other switches. Set the key to EXTERNAL_POWER_CUT in
   backend application.yml. Do not change NotificationEventConsumer's
   existing behaviour for a disabled family (no inbox item, no push, alert
   record still processed); add a test that proves it for this type.
3. NotificationPreferenceService: remove COMMAND_ACK and
   EXTERNAL_POWER_CUT from the event catalog.
4. Remove COMMAND_ACK from the Java sets and comments in
   NotificationFeatureSwitches and NotificationStormProtection. Do not
   delete notification templates or existing inbox rows; no migration.
5. Confirm the mobile app and admin web do not depend on receiving a
   COMMAND_ACK push and still render old items of both types. Report what
   you found; change them only if something breaks.
6. Check on the server (read-only) that application-prod.yml does not set
   notification.event-families.* in a way that overrides the new default.

Tests (JUnit 5): the list under "Phase 0A > Tests".

Verify: ./gradlew :backend:test. Do not deploy or commit. Report what
changed and what was verified, then stop and wait for approval.
```
---

## Phase 0 — Diagnosis and baseline

> **Status: COMPLETE 2026-12-07. Findings in section 3. Key results: disease already cured by the
> Dec 6 fix (63/63 commands terminal since deploy); two root causes found (SENT→DONE race, audit-log
> bug — the latter still live); 60s timeout confirmed (max reply 31.1s); DLQ replay recommended.**

**Goal:** know why commands are stuck today and record numbers to compare
against later. No code or data changes.

**Work**

1. Stuck commands: for the 614 open rows, group by status, month, source
   (`USER`/`SCHEDULE`) and `last_error`. Compare the dates with the commit
   that added the `DONE` publish in `CommandResultService`.
2. Dead-letter queue: read (without consuming) the 45 messages in
   `yantrago.command.result.dlq`; list status and failure reason.
3. Timing baseline from gateway logs for the last 30 days: time from
   "Command sent" to "Command reply" (median, p95, max). This sets the
   timeout value in Phase 1.
4. Count of machines that had two open commands at the same time
   (needed before Phase 2 can add a unique index).
5. Telemetry cost: average processing time per message in
   `TelemetryConsumer` and `DeviceEventConsumer` from logs or metrics.
6. Check whether admin web calls `POST /api/v1/commands`.
7. For each OFF command in the last 30 days, check whether an
   "External Power Cut" alarm followed within one minute, and whether the
   alarm also occurs without a preceding OFF command.

**Deliverable:** a short findings section appended to this document
(section 3, "Phase 0 findings").

**Acceptance:** every item in "Not yet verified" has an answer or is marked
"could not determine" with the reason.

**Implementation prompt**

```text
Phase 0 of docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Read-only: do not
change code, data or server configuration.

Using read-only SQL on production (ssh root@65.20.92.165,
sudo -u postgres psql -d yantrago) and the gateway/backend logs:
1. Break down the open machine_commands rows (status PENDING/QUEUED/SENT/ACK
   older than 10 minutes) by status, month, source and last_error. Explain
   each group's cause from the code history (git log on CommandResultService,
   CommandService, CommandStateMachine).
2. Inspect yantrago.command.result.dlq without consuming messages
   (rabbitmqctl / management API get with requeue). Report status and cause.
3. From gateway logs, compute median, p95 and max time between
   "Command sent to device" and "Command reply" per command.
4. Count machines that ever had two open commands at once.
5. Measure per-message processing time of TelemetryConsumer and
   DeviceEventConsumer.
6. Check whether admin-web sends commands.
7. For each OFF command in the last 30 days, check whether an
   EXTERNAL_POWER_CUT alarm followed within one minute, and how often the
   alarm occurs with no preceding OFF command.

Append the results as "Phase 0 findings" to the plan document. State what
could not be determined. Then stop and wait for approval.
```

---

## Phase 1 — Command timeout

> **Status: DEPLOYED TO PRODUCTION 2026-12-07 ~14:36 UTC (commit `b640a85`
> + hotfix `d394030`).** V57 applied. API verified live, heartbeat pipeline
> flowing, zero errors post-boot.
>
> **Deploy incident (honest record):** the first deploy attempt (~14:24)
> crash-looped the backend — `findByIdForUpdate` was parsed by Spring Data
> JPA as a derived query (`No property 'forUpdate' found for type 'UUID'`),
> a defect no unit test could catch because no test boots the repository
> layer. Rolled back within ~6 minutes; API downtime ~6 minutes total.
> Fixed with explicit `@Query` + `@Param` (commit `d394030`), proven by a
> foreground smoke-boot of the exact JAR on the production host (port
> 18099, RabbitMQ listeners disabled) before the real swap. Lesson recorded:
> every future backend deploy gets the same smoke-boot before the swap.
> Original verification status below.
>
> **Status before deploy: implemented and tested locally
> (2026-12-07).** Backend suite green (706+ tests, 0 failures — incl. 18 new
> processor tests, 6 scheduler tests, 4 consumer tests, 2 audit-fix
> regression tests); gateway suite green (incl. 6 registry tests, 5 new
> direction-guard tests). V58 backfill NOT written — pending explicit owner
> approval with exact SQL and row count (see "Existing stuck commands").
>
> **Deliberate deviations from the original design text below:**
> 1. Terminal verdicts (DONE/FAILED/TIMEOUT) are accepted from **every** open
>    state, not only the ones the strict chain allows. Phase 0 cause A showed
>    the SENT → DONE race cannot be prevented at the publisher, so the backend
>    must tolerate out-of-order results — otherwise the DLQ keeps filling with
>    real completions. Progress updates (QUEUED/SENT/ACK) keep strict forward
>    ordering; stale ones are dropped as no-ops in the processor.
> 2. The direction guard drops a contradicting reply **without consuming**
>    the pending entry, so the pending command's own reply can still arrive
>    (the plan said "logged and dropped" — the entry-keeping detail is the
>    only way the pending command can still complete normally).
> 3. Audit-log fix (D10) implemented here as approved: composite key parts
>    (id, created_at) are assigned in `AuditLogService.persistAuditLog`
>    before `save()`, never in `@PrePersist`.
>
> **Schedule-interplay verification (P1-8):** no code change needed.
> `ScheduleExecutionService.sweep` treats TIMEOUT as terminal
> (`TERMINAL_COMMAND_STATES` includes it) and its own inline `timeoutCommand`
> reconciler remains as the backstop for results lost entirely. With Phase 1
> the generic 60s sweep fires first: the command reaches TIMEOUT through the
> shared processor, the schedule callback `onScheduledCommandResult` records
> the error and leaves the run DISPATCHED, and the existing retry pass
> re-dispatches or finishes FAILED exactly as before. A run cannot be timed
> out twice because the command row lock inside the processor serializes
> both closers, and the loser sees a terminal state and drops the result.

> **Pre-verification gap audit (2026-12-07) — three gaps found and fixed,
> suites green again after the fixes:**
> 1. **Registry-expiry timing race (real bug).** Registry entries expired at
>    exactly the timeout measured from gateway dispatch, but the backend
>    closes commands at creation + timeout plus up to one sweep interval
>    (10s) — a reply arriving in that window would have been dropped at the
>    gateway while the command was still open backend-side: a false TIMEOUT
>    for a machine that complied. Fix: the registry expiry is now a separate,
>    deliberately generous setting (command.pending-entry-expiry-seconds,
>    default 120). The backend remains the authoritative decider of lateness
>    — it drops stale results gracefully under the row lock, so gateway-side
>    expiry only needs to be a backstop, never tighter than the backend's
>    worst-case close.
> 2. **Non-atomic peek-then-remove in the gateway reply path (real race).**
>    The direction guard peeked at the entry and the credit step removed it
>    in two separate map operations; a concurrent dispatch overwriting the
>    entry in between would have been credited with the old command's reply
>    — the exact P13 bug the guard exists to prevent. Fix: atomic
>    compare-and-remove (removeIfSame); a stale peek means the reply is not
>    credited. New registry test covers the race.
> 3. **V57/V58 Flyway ordering trap.** The index migration was numbered V58
>    while V57 was reserved for the not-yet-approved backfill. Since Flyway
>    applies migrations strictly in version order (no out-of-order), writing
>    V57 later would have failed validation on every environment that already
>    applied V58. Fix: the index migration is renumbered to V57 (nothing was
>    deployed yet); the backfill, once approved, will be written as V58.
> Also removed per the no-dead-code rule: CommandService.transitionCommand,
> recordAttempt and updateConfirmedRelayState (logic moved into
> CommandResultProcessor; zero production callers remained) plus their
> tests, and the now-unused constructor dependencies.

**Goal:** every command reaches a terminal status. An unanswered command
becomes `TIMEOUT` after a fixed time, with the same audit trail, live update
and notification as any other result.

### Design

- **Timeout value:** `command.timeout-seconds`, default `60`. Confirm against
  the Phase 0 p95/max reply time.
- **State machine** (`CommandStateMachine`): add `PENDING → TIMEOUT`
  (today only `QUEUED`, `SENT`, `ACK` can time out).
- **Job** (`CommandTimeoutScheduler`, backend, new): runs every
  `command.timeout-check-interval-ms` (default `10000`). Selects open
  commands with `created_at` older than the timeout, at most 200 per run,
  oldest first. Each command is closed in its own transaction.
- **Row lock:** the consumer and the job can touch the same command at the
  same moment. Both load the command with a pessimistic lock
  (`findByIdForUpdate`), re-check the status inside the lock, then act.
- **Shared result handling:** today the side effects of a status change
  (attempt record, live broadcast, notification, schedule callback) live in
  `CommandResultConsumer`. Move them into one service
  (`CommandResultProcessor`) used by both the consumer and the job, so a
  timeout produces exactly what a gateway-reported result produces.
- **Late results (fixes P2):** a result for a command that is already
  terminal is logged at INFO and acknowledged. It is not thrown and not
  dead-lettered. The relay state is unaffected: the next heartbeat still
  reports the real relay bit.
- **Scheduled commands:** `ScheduleExecutionService.sweep` already times out
  schedule runs after `schedule.dispatch-timeout-minutes` (5). With this
  phase the command itself times out first and reaches the schedule through
  the normal result callback. Verify the retry behaviour stays the same and
  that a run is not timed out twice.
- **Gateway** (`PendingCommandRegistry`): store the registration time and
  the command type (ON/OFF) with the command id. An entry older than the
  timeout is ignored and removed, so a reply that arrives after the timeout
  is not credited to a later command.
- **Direction guard:** the reply text reveals the direction of the command
  it answers ("Cut off the fuel supply" = OFF, "Restore fuel supply" = ON).
  `CommandResultService` already infers this state. If the inferred state
  contradicts the pending command's type — for example an OFF-direction
  reply arrives while an ON command is pending — the reply must not be
  credited to that command. It is a late reply to an earlier command and is
  logged and dropped. Without this, a slow reply to a timed-out command can
  complete a newer command before the device has even received it.
- **Fencing-protocol note:** `FencingProtocolHandler` also reports replies
  through `processCommandReply`, but its reply texts are not the Concox
  BR05 texts the inference was written for. Production today is Concox-only;
  when fencing devices join, their reply texts need mapping in the same
  place. One sentence in the code comment is enough for now.
- **Mobile:** the follow window must be longer than the server timeout so
  the app sees `TIMEOUT` (handled fully in Phase 3; here only confirm that
  `TIMEOUT` shows the existing failure message).

### Existing stuck commands

The 614 old open commands must not go through the new job: each would send
a "command timed out" notification to a user for a command that is months
old.

- Migration `V58__close_stale_commands.sql`: set status `TIMEOUT`,
  `completed_at = now()`, `last_error = 'Closed by timeout backfill'` for
  open commands older than one hour. No notifications.
- This is a production data change and **needs explicit approval** before
  the migration is written.
- The job additionally ignores commands older than 24 hours, as protection
  against the same thing happening after a long outage.

### Database

- `V58__close_stale_commands.sql` (above).
- `V57__open_commands_index.sql`: partial index for the job's query:
  `CREATE INDEX idx_machine_commands_open ON machine_commands(created_at) WHERE status IN ('PENDING','QUEUED','SENT','ACK');`

### Files

| Service | File | Change |
|---|---|---|
| backend | `service/CommandStateMachine.java` | `PENDING → TIMEOUT` |
| backend | `service/CommandTimeoutScheduler.java` (new) | the job |
| backend | `service/CommandResultProcessor.java` (new) | shared result handling |
| backend | `queue/CommandResultConsumer.java` | delegate to the processor; drop late results |
| backend | `repository/CommandRepository.java` | `findByIdForUpdate`, open-command query |
| backend | `application.yml` | `command.timeout-seconds`, `command.timeout-check-interval-ms` |
| gateway | `service/PendingCommandRegistry.java` | entry age, expiry |
| DB | `V57`, `V58` | above |

### Tests

- State machine: `PENDING → TIMEOUT` allowed; terminal states still closed.
- Job: closes a command older than the timeout; leaves a younger one; skips
  commands older than 24 hours; respects the batch limit.
- Processor: a timeout writes the attempt record, the broadcast and the
  notification outbox row.
- Consumer: a result for a terminal command is acknowledged without an
  exception and without changing the row.
- Race: result and timeout for the same command; exactly one wins.
- Schedule: a timed-out scheduled command leads to one retry decision.
- Gateway: an expired pending entry is not returned.
- Gateway, direction guard: an OFF-direction reply while an ON command is
  pending is dropped — the ON command is not completed by it and still
  times out on its own. A matching-direction reply is credited normally.

### Acceptance

- A command sent to a device that does not reply shows `TIMEOUT` in the
  database and in the app within timeout + 10 seconds.
- No open command older than timeout + 30 seconds exists after the phase is
  live for a day.
- No new messages in `command.result.dlq` from late results.

### The 45 existing dead-lettered messages

Phase 0 identifies what they are. After this phase is live, decide per
group: discard (stale results for commands the timeout backfill closed),
or replay into the fixed consumer. Replaying is only safe for messages
whose failure cause this phase removed (late results); anything else
re-dead-letters. This is a queue operation, not a code change, and needs
owner approval (D9).

### Rollout

Backend first (migrations run on boot), then gateway. Rollback: previous
JARs; the migrations are additive apart from the approved backfill.

**Implementation prompt**

```text
Implement Phase 1 (Command timeout) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Follow AGENTS.md; this is a
Medium change touching backend, device-gateway and database/migrations.

Before coding, read: CommandService, CommandStateMachine,
CommandResultConsumer, CommandBroadcastService, ScheduleExecutionService
(sweep and onScheduledCommandResult), CommandRepository,
PendingCommandRegistry, CommandResultService, and the Phase 0 findings.

Build:
1. CommandStateMachine: allow PENDING -> TIMEOUT.
2. CommandResultProcessor (backend service): one method that applies a
   result to a command under a row lock (findByIdForUpdate), records the
   attempt, and after commit runs the broadcast, the notification outbox
   write and the schedule callback. Move this logic out of
   CommandResultConsumer without changing its behaviour.
3. CommandResultConsumer: delegate to the processor. A result for a command
   already in a terminal status is logged at INFO and acknowledged, never
   thrown.
4. CommandTimeoutScheduler: @Scheduled, interval and timeout from
   configuration (command.timeout-check-interval-ms=10000,
   command.timeout-seconds=60). Each run takes at most 200 open commands
   older than the timeout and younger than 24 hours, oldest first, and
   closes each through the processor in its own transaction with error
   text "No response from device within <n> seconds".
5. Flyway V57: partial index on machine_commands(created_at) for open
   statuses. Do NOT write V58 (backfill of old stuck commands) until the
   user has approved the data change; ask first and show the exact SQL and
   the row count it will touch.
6. PendingCommandRegistry: keep registration time and command type with
   each entry; ignore and remove entries older than the timeout (same
   configuration key, gateway side).
6a. Direction guard in CommandResultService: the reply text reveals the
   direction of the command it answers (cut-off = OFF, restore = ON). When
   the inferred state contradicts the pending command's type, do not credit
   the reply to that command — log at WARN and drop it. The command then
   ends by timeout on its own. A matching-direction reply is processed as
   today. Add a test for both cases.
7. Confirm scheduled commands: a command that times out reaches
   ScheduleExecutionService once and the run is not also timed out by
   sweep. Fix the interplay if needed and explain what you changed.

Tests (JUnit 5): the list under "Phase 1 > Tests" in the plan, including
the race between a late result and the timeout.

Verify: ./gradlew :backend:test :device-gateway:test. Do not deploy.
Report what changed, what was verified, and anything that behaves
differently from the plan. Then stop and wait for approval.
```

---

## Phase 2 — One command per machine at a time

> **Status: implemented and tested locally, NOT yet committed/deployed
> (2026-12-07).** Backend suite green (incl. 4 new dispatch-refusal tests
> with an honest 8-thread concurrency test, the schedule refusal test and
> the 409 handler test); gateway suite green (incl. 4 new register-before-
> write tests); mobile 517 tests green (incl. both 409 widget tests and 2
> provider mapping tests), analyze clean at the 65-info-lint baseline.
>
> **Deployment ordering constraint:** V59 fails loudly on purpose if any
> machine still has two open commands. Production has 614 stuck commands
> with many same-machine duplicates, so the V58 backfill MUST run before
> the Phase 2 backend boots — otherwise Flyway aborts the deploy. Correct
> order: deploy Phase 1 → verify → DLQ replay → V58 backfill → deploy
> Phase 2.
>
> **Gap audit (2026-12-07, pre-commit re-verification) — one real defect
> found and fixed, backend suite green again after the fix:**
> 1. **Unique-violation mapping was too broad (fixed).** `dispatch` mapped
>    ANY `DataIntegrityViolationException` to the 409 "machine busy" refusal
>    — including unrelated FK/not-null violations, which would have been
>    misreported to users instead of surfacing as real server errors. Fix:
>    `isOneOpenCommandViolation` now checks Hibernate's constraint name (and
>    the cause-chain messages as fallback) for `uq_machine_commands_one_open`
>    specifically; anything else rethrows unchanged. New regression test
>    proves unrelated violations propagate as-is.
> 2. **Test-depth limitation (documented, no code change).** The 8-thread
>    concurrency test simulates the unique-index violation with a mock — it
>    proves the mapping logic, not the real Postgres index, because the
>    project has no database integration-test infrastructure (no
>    Testcontainers). The real proof is the acceptance test on production:
>    two phones pressing simultaneously on one machine.
> 3. Verified NOT gaps: admin-web send-command hook is dead code (no change
>    needed); the schedule retry of a refused run is bounded by cycle end
>    (no infinite loop); the mobile ErrorInterceptor preserves the response
>    body so the 409 `code` field survives to the provider; l10n key order
>    is byte-identical across en/hi/mr; V59's guard clause, partial-index
>    DDL and both file copies are correct; no command-creation path bypasses
>    `CommandService.dispatch`.
>
> **Notes:**
> - admin-web needs no change: Phase 0 found it never sends commands.
> - A refused scheduled command stays PENDING without consuming an attempt;
>   the existing sweep retry pass re-dispatches it, still bounded by the
>   cycle end. A stale ON slot is still MISSED — busy-machine deferral does
>   not weaken the never-fire-late safety rule.


**Goal:** a machine has at most one open command. A second request while one
is open is refused with a clear message instead of corrupting the first.

### Design

- **Guarantee in the database:** partial unique index
  `uq_machine_commands_one_open ON machine_commands(machine_id) WHERE status IN ('PENDING','QUEUED','SENT','ACK')`.
  A check in Java alone cannot stop two requests that arrive in the same
  millisecond; the index can.
- **Backend** (`CommandService.dispatch`): check for an open command first
  (fast path, clear error). If the insert still hits the unique index, map
  the constraint violation to the same error.
  New `CommandInProgressException` → HTTP `409` with error code
  `COMMAND_IN_PROGRESS` through `GlobalExceptionHandler`.
- **Auto schedule** (`ScheduleExecutionService`): a scheduled command that
  is refused is not a failure of the device. The run stays pending and the
  existing retry pass tries again.
- **Gateway** (fixes P4): register the pending command **before** writing to
  the socket; remove it again if the write fails. `register` keeps its
  warning when it overwrites an entry; after this phase that warning means a
  bug.
- **Mobile:** `409 COMMAND_IN_PROGRESS` shows a localized message
  ("A command is already in progress for this machine") in both places that
  send commands: `on_off_button.dart` and `machine_action_pills.dart`. New
  key in `app_en.arb`, `app_hi.arb`, `app_mr.arb` (same key order in all
  three), then `flutter gen-l10n`.
- **Admin web:** same handling if Phase 0 found that it sends commands.

### Why Phase 1 comes first

Without the timeout, one lost reply would leave an open command on that
machine forever and the unique index would block every later command. The
index also cannot be created while old duplicate open commands exist; the
Phase 1 backfill removes them.

### Database

- `V59__one_open_command_per_machine.sql`: the unique index above. The
  migration first fails loudly if any machine still has two open commands.

### Tests

- Backend: second command while one is open → 409 with the error code;
  after the first is `DONE`/`FAILED`/`TIMEOUT` a new one is accepted; two
  concurrent requests → exactly one accepted.
- Schedule: a refused scheduled command is retried, not marked failed.
- Gateway: reply handled correctly when it arrives immediately after the
  write; failed write leaves no pending entry.
- Mobile: widget tests for the 409 message in both senders; l10n catalog
  completeness test passes.

### Acceptance

- Two phones pressing ON and OFF on the same machine at the same moment:
  one command completes normally, the other shows the "in progress"
  message, and no command is left open.

### Rollout

Backend, then gateway, then the app release. An older app version receives
the 409 as a generic command failure, which is acceptable.

**Implementation prompt**

```text
Implement Phase 2 (One command per machine) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Phase 1 must be live first.
Follow AGENTS.md; Medium change across backend, device-gateway, mobile and
database/migrations.

Build:
1. Flyway V59: partial unique index uq_machine_commands_one_open on
   machine_commands(machine_id) for statuses PENDING, QUEUED, SENT, ACK.
   Guard: raise an exception if any machine has more than one open command.
2. Backend: CommandInProgressException, mapped by GlobalExceptionHandler to
   HTTP 409 with code COMMAND_IN_PROGRESS in the standard error format.
   CommandService.dispatch checks for an open command and also maps the
   unique-index violation to the same exception.
3. ScheduleExecutionService: a refused scheduled dispatch leaves the run
   for the existing retry pass; it is not recorded as a device failure.
4. Gateway CommandDispatchService: register the pending command before the
   socket write and remove it if the write fails.
5. Mobile: handle 409/COMMAND_IN_PROGRESS in on_off_button.dart and
   machine_action_pills.dart with a new l10n key in app_en/hi/mr.arb
   (identical key order and metadata), then run flutter gen-l10n. Never
   show the raw error text.
6. If admin-web sends commands (see Phase 0 findings), handle the 409 there.

Tests: the list under "Phase 2 > Tests", including a concurrent-request
test that proves only one command is created.

Verify: ./gradlew :backend:test :device-gateway:test; in mobile/:
D:\flutter\bin\dart format on changed files, flutter analyze (baseline 65
info lints), flutter test. Do not deploy or commit. Report, then stop and
wait for approval.
```

---

## Phase 3 — Lighter app polling and a single refresh

**Goal:** the app adds as little load as possible while waiting for a
command, and refreshes the machine exactly once when it completes.

### Design

- **One place decides "the command finished".** `CommandNotifier` invokes
  its completion callback the first time a command becomes terminal, no
  matter which channel reported it (live channel, polling). Remove the
  separate invalidations in:
  - `command_socket_provider.dart` (`handleCommandStatusFrame`),
  - the poll loop in `command_provider.dart`,
  - the `ref.listen(commandProvider, …)` blocks in `machine_detail_page.dart`
    and `machine_action_pills.dart`.
- **What is refreshed:** `DONE` → machine detail, machine list, command
  history. `FAILED`/`TIMEOUT` → command history only (the machine state did
  not change).
- **Polling schedule:** replace the fixed 2 s × 30 with a growing delay:
  2, 3, 5, 8, 10, 10, … seconds, each with ±20% random spread so thousands
  of apps do not ask in the same instant. Total window = server timeout
  + check-interval + 15 s (**85 s** with the defaults), so the app always
  sees `TIMEOUT`. The check interval is part of it because the sweep can
  run up to 10 s after the timeout moment; a window of timeout + 15 s
  leaves only a 5 s margin and the app could stop watching just before the
  timeout becomes visible.
- **When the live channel is connected:** poll only every 10 s as a safety
  net. The notifier gets the connection state through an injected callback,
  the same way `onMachineStateConfirmed` is injected today.
- **Rate limit:** on HTTP 429 wait for the `Retry-After` time before the
  next poll.
- **Dead code:** `clearPending()` in `CommandNotifier` is never called —
  the safety timeout its comment describes does not actually exist. Either
  wire it (cancel the busy state when the follow window ends without a
  terminal status) or delete it. Prefer wiring it: without it, a command
  whose terminal update is lost by every channel leaves the button busy
  forever.
- **Unchanged:** the status never changes before the device acknowledges.

### Files

| File | Change |
|---|---|
| `features/commands/providers/command_provider.dart` | single completion callback, backoff, socket-aware polling, 429 handling |
| `features/commands/providers/command_socket_provider.dart` | apply status only; no invalidation |
| `features/machines/pages/machine_detail_page.dart` | remove duplicate listener |
| `features/machines/widgets/machine_action_pills.dart` | remove duplicate listener |
| `test/features/command_status_realtime_test.dart`, `machine_detail_page_test.dart` | updated and extended |

### Tests

- A command reported `DONE` by the live channel and then by polling
  refreshes the machine once.
- `FAILED` and `TIMEOUT` do not refetch the machine.
- Polling delays follow the schedule (fake clock); slow polling while
  connected; stops at terminal; stops when the notifier is disposed.
- 429 with `Retry-After` delays the next request.
- Existing page test still passes: status flips after acknowledgement
  without manual refresh.

### Acceptance

- One command with the live channel connected causes at most 1 status
  request per 10 s and exactly one machine refetch.
- With the live channel off, at most 12 status requests over the full
  window (today: 30).

### Rollout

App release only. Works against the current backend.

**Implementation prompt**

```text
Implement Phase 3 (Lighter app polling, single refresh) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Mobile only. Follow AGENTS.md
section 22 and the verification commands in section 25.

Build in mobile/lib:
1. CommandNotifier: call onMachineStateConfirmed exactly once, the first
   time the tracked command becomes terminal, from applyStatusUpdate
   (so it does not matter whether the socket or the poll reported it).
   Pass the terminal status so the provider wiring refreshes machine
   detail + machine list + history on DONE and only history on FAILED or
   TIMEOUT.
2. Remove the now-duplicate invalidations from command_socket_provider.dart,
   the poll loop, machine_detail_page.dart and machine_action_pills.dart.
   Keep the behaviour that the pill/hero shows the confirmed state only.
3. Replace the fixed poll interval with the schedule 2,3,5,8,10,10,...
   seconds with +/-20% jitter, total window 85 s — server timeout plus
   check interval plus margin (configurable through the constructor for
   tests). While the command socket for that machine is
   connected, poll every 10 s only; inject the connection check as a
   callback, do not read providers inside the notifier.
4. On HTTP 429 wait for Retry-After before the next poll.

Tests: the list under "Phase 3 > Tests", using fake async time. Confirm the
existing "status flips without refresh" page test still fails if the fix is
removed.

Verify: dart format on changed files, flutter analyze (baseline 65 info
lints), full flutter test. Do not commit. Report, then stop and wait for
approval.
```

---

## Phase 4 — Faster result processing

**Goal:** fewer messages and fewer database round trips per command, with
the order of status changes preserved.

### Design

- **One completion message.** Today a successful reply produces `ACK` and
  then `DONE` (two messages, two processing passes). The gateway publishes a
  single `DONE` carrying the attempt count and the confirmed state. A failed
  reply still produces one `FAILED`.
  - `CommandResultMessage` in `shared/` keeps its shape (rule 17).
  - State machine: allow `SENT → DONE` and `PENDING → DONE` (the reply can
    overtake the `SENT` message, because `SENT` is published from the queue
    thread and the reply from the device thread).
  - `ACK` stays in the enum so old rows and an old gateway still work.
- **One transaction per message.** `CommandResultProcessor` (from Phase 1)
  loads the command once under lock, updates status, attempt, relay state
  and the notification outbox row, and saves once. Today
  `transitionCommand` and `recordAttempt` are two transactions and
  `recordAttempt` saves the command twice.
- **Notifications:** unchanged by this phase. The "Command Acknowledged"
  notification was already removed in Phase 0A, so the user gets one
  notification per command (`MACHINE_ON`/`MACHINE_OFF`) before and after.
- **Ordering:** the result listener stays at one consumer. Parallel
  consumers on one queue would let `DONE` be processed before `SENT`.
  Set the prefetch explicitly (50). If one consumer is not enough at the
  Phase 7 load test, the next step is several queues keyed by command id;
  that is not built now.
- **Dead-letter visibility:** a gauge for the depth of
  `command.result.dlq` and a WARN log when it grows, next to the existing
  notification health indicators.
- **Heartbeat must not overwrite a newer command-confirmed state.**
  `TelemetryConsumer.updateRelayState` rewrites `relay_state` on every
  heartbeat, unconditionally. A heartbeat the device generated *before* the
  relay switched can finish processing *after* the command-confirmed write
  and flip the state back, so the app shows the pre-command state until the
  next heartbeat. Guard the upsert: skip the `relay_state` overwrite when
  the stored `last_seen_at` is newer than the heartbeat's own
  `recorded_at`. The heartbeat still updates voltage, battery, GSM and
  online status — only the stale relay bit is dropped. Covers both this
  race and the "stale heartbeat overtakes command" case in general.
- **Heartbeat path:** at 10,000 devices the heartbeat stream is far larger
  than the command stream. Using the Phase 0 measurement, decide whether
  `TelemetryConsumer`/`DeviceEventConsumer` need batching or parallel
  consumers keyed by device. Any change there is specified as an addendum
  to this phase before it is built.

### Deploy order (compatibility)

1. Backend that accepts both the old sequence (`SENT`, `ACK`, `DONE`) and
   the new one (`SENT`, `DONE` in either order).
2. Gateway that sends the new sequence.

### Tests

- State machine: new transitions; `DONE` then late `SENT` leaves `DONE`.
- Processor: one command load and one save per message (repository
  interaction test); attempt row has sent and acknowledged times.
- Gateway: a successful reply publishes exactly one `DONE` with the
  confirmed state; a failure publishes one `FAILED`.
- Compatibility: old three-message sequence still ends in `DONE`.
- Heartbeat guard: a heartbeat whose `recorded_at` is older than the
  stored `last_seen_at` does not overwrite `relay_state` but still updates
  voltage/battery/GSM/online. A heartbeat newer than the stored state
  updates everything including `relay_state`.

### Acceptance

- Two result messages per successful command (was three).
- One notification per command.
- Audit unchanged: `machine_commands` and `command_attempts` hold the same
  final information as before.

**Implementation prompt**

```text
Implement Phase 4 (Faster result processing) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Follow AGENTS.md; Medium
change in backend and device-gateway. Do not change the shape of
CommandResultMessage in shared/.

Build:
1. CommandStateMachine: allow SENT -> DONE and PENDING -> DONE.
2. CommandResultProcessor: handle each result message in one transaction
   with one locked load and one save of the command; record the attempt,
   the confirmed relay state and the notification outbox row in that
   transaction; broadcast after commit. Remove the double save in
   recordAttempt. A SENT that arrives after DONE is ignored.
3. Gateway CommandResultService: on a successful device reply publish a
   single DONE (attemptCount 1, confirmed state); on failure a single
   FAILED. Keep the reply-text state detection unchanged.
4. The ACK notification was already removed in Phase 0A. Confirm that a
   command completed by a single DONE still produces exactly one
   notification (MACHINE_ON or MACHINE_OFF).
5. Set an explicit prefetch of 50 on the command result listener and keep
   a single consumer. Do not add parallel consumers.
6. Add a Micrometer gauge and WARN log for the depth of
   yantrago.command.result.dlq, following NotificationHealthIndicators.
7. Heartbeat guard in TelemetryConsumer.updateRelayState: the upsert must
   not overwrite relay_state when the stored last_seen_at is newer than
   the heartbeat's own recorded_at. Voltage, battery, GSM and online still
   update unconditionally. The command-confirmed write in
   CommandResultProcessor already sets last_seen_at to now, which is what
   protects it. Check the other telemetry paths that write device_states
   for the same unconditional upsert.
8. Read the Phase 0 telemetry measurement. If the heartbeat path cannot
   sustain about 170 messages per second, write a short addendum proposal
   in the plan document; do not implement it in this phase.

Tests: the list under "Phase 4 > Tests", including the old three-message
sequence for compatibility.

Verify: ./gradlew :backend:test :device-gateway:test. Do not deploy.
Report, then stop and wait for approval.
```

---

## Phase 5 — Gateway dispatch resilience

**Goal:** one bad device connection cannot delay commands for other
devices, and a failed send always ends as `FAILED` immediately.

### Design

- **Connection object.** `DeviceConnectionRegistry` keeps four parallel
  maps and only the `OutputStream`. Replace them with one
  `DeviceConnection` per IMEI (client id, protocol, socket, output stream,
  write lock) behind the same public methods, so callers do not change.
- **Write timeout.** Blocking sockets have no write timeout. The write runs
  on a small bounded executor; the caller waits at most
  `tcp.server.command-write-timeout-ms` (default `5000`). On timeout the
  socket is closed, the device thread ends and unregisters the connection,
  and the command is reported `FAILED` ("Send to device timed out").
- **Send failures** go through the normal unregister path. Today
  `sendCommand` removes one map entry and leaves the others.
- **Dispatch off the queue thread.** `CommandConsumer` hands the command to
  a bounded executor and returns, so the queue thread never waits on a
  socket. Per-machine order is already guaranteed by Phase 2 (one open
  command per machine). If the executor is full, the command is reported
  `FAILED` ("Gateway busy"), never dropped silently.
- **Unexpected errors** in dispatch are caught and reported as `FAILED`
  rather than dead-lettering the command.
- **Logging (fixes P9).** Build the hex dump only when debug logging is
  enabled; default `com.yantrago.gateway.tcp` to `INFO`. At 10,000 devices
  the current logging writes several lines per heartbeat.
- **Interface for Phase 6.** `DeviceConnection.send(bytes, timeout)` is the
  contract the Netty implementation will also fulfil, so Phase 6 does not
  touch `CommandDispatchService`.

### Tests

- A write that blocks is abandoned after the timeout, the connection is
  closed and unregistered, the result is `FAILED`.
- A blocked device does not delay a command to another device.
- Failed write leaves no registry entries and no pending command.
- Full executor → `FAILED` result.
- Registry behaviour from SEC-10 (reconnect replaces, stale disconnect
  ignored) is unchanged.

### Acceptance

- With one simulated device that stops reading, commands to other devices
  complete in normal time.
- Gateway log volume at INFO: no per-packet lines.

**Implementation prompt**

```text
Implement Phase 5 (Gateway dispatch resilience) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. device-gateway only. Follow
AGENTS.md; do not change protocol parsing (rules 13 and 16) - read
docs/YANTRAGO_PROJECT_STRUCTURE.md section 11 first.

Build:
1. DeviceConnection (clientId, protocol, socket, output stream, write lock)
   with send(byte[] packet, Duration timeout). DeviceConnectionRegistry
   keeps its public methods but stores DeviceConnection objects; the three
   TCP servers pass the socket when registering. Preserve the SEC-10
   ownership rules exactly.
2. Write timeout: run the write on a bounded executor and wait at most
   tcp.server.command-write-timeout-ms (default 5000). On timeout close the
   socket and report the command FAILED. A failed write unregisters the
   connection through the normal path.
3. CommandConsumer: hand dispatch to a bounded executor
   (gateway.command.dispatch-threads, default 8, bounded queue). When the
   executor rejects, publish FAILED "Gateway busy". Catch unexpected
   exceptions in dispatch and publish FAILED.
4. Logging: guard hex-dump construction with log.isDebugEnabled() in all
   three TCP servers; set com.yantrago.gateway.tcp to INFO in
   application.yml.
5. Keep CommandDispatchService depending only on the registry interface so
   Phase 6 can replace the transport underneath.

Tests: the list under "Phase 5 > Tests", including a device socket that
never reads.

Verify: ./gradlew :device-gateway:test, then run the simulator locally
against the gateway and send ON/OFF commands. Do not deploy. Report, then
stop and wait for approval.
```

---

## Phase 6 — Non-blocking device connections (Netty)

**Goal:** the gateway holds 10,000+ device connections with a small, fixed
number of threads.

This is a Major change (AGENTS.md section 24 checklist applies). It changes
how every device connects, so it ships behind a switch and only after the
simulator soak tests pass.

### Design

- **Transport only.** Packet parsing and protocol handlers
  (`ConcoxV5ProtocolHandler`, JT808, fencing) are untouched. The existing
  call `protocolRouter.handlePacket(packet, clientId)` stays the entry
  point.
- **Pipeline per connection:**
  1. idle handler: login deadline (`login-timeout-ms`) and idle limit
     (`max-idle-timeout-ms`), same values as today;
  2. frame decoder: the existing framing logic
     (`extractPacketsWithConsumed`, and the equivalents in the JT808 and
     fencing servers) moved into a decoder without changing its rules;
  3. packet handler: calls the protocol router and writes the response.
- **No blocking on I/O threads.** Protocol handlers publish to RabbitMQ and
  may read Redis/DB at login. They run on a separate executor group that
  keeps the packets of one connection in order.
- **Connection limit:** `tcp.server.max-connections` stays as a safety
  limit, default raised to `20000`; connections above it are refused and
  counted, as today.
- **Registry:** a Netty-backed `DeviceConnection` implementing the Phase 5
  `send(bytes, timeout)` contract (non-blocking write with a write
  timeout).
- **Metrics:** keep `tcp.active.connections`, `tcp.packets.processed`,
  `tcp.connections.rejected`.
- **Switch:** `tcp.server.engine: blocking | netty`, default `blocking`
  until sign-off. After two weeks stable on `netty` the blocking servers and
  the switch are deleted (a follow-up task, so the old path does not stay
  as permanent duplicate code).
- **Dependency:** check whether Netty is already on the gateway classpath
  (AGENTS.md lists it as part of the stack). If it must be added, use a
  stable release older than 7 days and add it through Gradle.

### Sub-phases (each stops for approval)

- **6a** Concox V5 server on Netty, behind the switch. Framing parity tests.
- **6b** Fencing and JT808 servers on Netty.
- **6c** Soak on staging, production switch, later removal of the blocking
  servers.

### Tests

- Framing parity: for a corpus of real packets taken from production logs
  (heartbeat, login, location, command reply, split and merged TCP
  segments), old and new framing return identical packets.
- Login, heartbeat, command and reply end-to-end against the simulator on
  the Netty engine.
- Login deadline and idle limit close the connection as before.
- Connection limit refuses and counts.
- Reconnect of the same IMEI replaces the old connection (SEC-10).
- Soak: 1,000 then 10,000 simulated devices for 30 minutes; thread count
  stays flat; no lost heartbeats.

### Acceptance

- 10,000 simulated devices connected with heartbeats, gateway thread count
  under 100, heap stable.
- Real devices on staging behave identically on both engines.

### Rollback

Set `tcp.server.engine=blocking` and restart the gateway.

**Implementation prompt**

```text
Implement Phase 6a (Concox V5 on Netty) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Major change: apply the
AGENTS.md section 24 checklist. Rules 13 and 16: read
docs/YANTRAGO_PROJECT_STRUCTURE.md section 11 first; do not modify protocol
parsing or ConcoxV5ProtocolHandler behaviour.

Before coding, present a short design note and wait for approval:
- whether Netty is already a dependency of device-gateway, and the exact
  version you would use if not;
- the pipeline (idle handler, frame decoder, packet handler) and the
  executor that runs protocol handlers off the I/O threads while keeping
  per-connection packet order;
- how the frame decoder reuses the rules of extractPacketsWithConsumed
  unchanged;
- how the Netty connection implements DeviceConnection.send from Phase 5.

Then build:
1. NettyConcoxV5Server, selected by tcp.server.engine=netty (default
   blocking). Same port, same configuration keys, same metrics, same
   login-deadline, idle-limit and max-connections behaviour (default
   max-connections 20000 for the Netty engine).
2. A framing parity test that feeds the same byte streams (single packets,
   merged packets, packets split across reads, garbage between packets,
   0x78 and 0x79 frames) to the old and new framing and asserts identical
   output. Use real packet samples from the gateway logs.
3. End-to-end tests with the simulator: login, heartbeat, ON/OFF command
   and reply on the Netty engine.

Verify: ./gradlew :device-gateway:test; run the simulator with 1,000
devices locally and report thread count and heap. Do not deploy and do not
change the default engine. Report, then stop and wait for approval before
6b.
```

---

## Phase 7 — Load test and capacity sign-off

**Goal:** measured proof of what the system handles, on staging, before
10,000 users are promised.

### Work

- **Simulator:** confirm `CommandResponder` answers relay commands with the
  real reply texts and after a realistic delay; add an option for a share
  of devices that never reply and a share that reply late.
- **Command storm:** a script that logs in N test users and sends N
  commands within a set time window against staging. Use tooling already in
  the repository where possible; check before adding a dependency.
- **CI:** extend `.github/workflows/load-test.yml` with a command-storm
  input next to the existing device-count input.
- **Scenarios:**

| Scenario | Devices | Commands | Pass criteria |
|---|---|---|---|
| Steady state | 10,000 with heartbeats, 30 min | none | no lost heartbeats, queues stay near empty, memory stable |
| Burst | 10,000 | 1,000 in 10 s | p95 press → `DONE` under 5 s, no open commands afterwards |
| Large burst | 10,000 | 10,000 in 60 s | all commands terminal within timeout + 30 s, DLQ empty |
| Silent devices | 10,000, 5% never reply | 1,000 in 10 s | silent ones end `TIMEOUT`, others unaffected |
| Same machine | 1 | 50 at once | 1 accepted, 49 refused with 409 |
| Hung socket | 10,000, 10 stop reading | 1,000 in 10 s | others complete in normal time |

- **Report:** results per scenario, the first limit reached, and the
  server size needed for the target. Appended to this document.

**Implementation prompt**

```text
Implement Phase 7 (Load test and capacity sign-off) of
docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md. Staging only; never run load
against production.

1. Read simulator/ (CommandResponder, ConcoxV5Simulator, FencingSimulator,
   SimConfig) and .github/workflows/load-test.yml. Report what already
   exists for commands.
2. Extend the simulator: reply to relay commands with the production reply
   texts after a configurable delay; configurable share of devices that
   never reply, reply late, or stop reading from the socket.
3. Add a command-storm runner (N users, N commands, time window) using
   tooling already in the repo; ask before adding any dependency.
4. Add the storm inputs to load-test.yml.
5. Run the scenarios in the plan's Phase 7 table against staging once the
   user confirms staging is sized for it. Record per scenario: p50/p95/max
   time from request to DONE, open commands afterwards, DLQ depth, CPU,
   memory and thread counts of backend and gateway.
6. Append a results section to the plan document: what passed, what did
   not, the first limit reached, and the recommended production server
   size. State clearly which scenarios were not run and why.

Then stop and wait for approval.
```

---

## Infrastructure checklist (not code)

Done with the server upgrade; listed so nothing is forgotten.

| Item | Today | For 10,000 devices |
|---|---|---|
| Server | 1 vCPU, 951 MB | sized from the Phase 7 report |
| JVM heap per service | 256 MB | sized from the Phase 7 report |
| systemd `TasksMax` | 953 | raise for both services |
| nginx `worker_connections` | 768 | above 2 × (devices + concurrent app connections) |
| nginx `limit_req` | 10 requests/s per IP | review: many mobile users share one carrier IP |
| nginx stream proxy for device ports | in use | confirm timeouts and connection limits |
| PostgreSQL `max_connections` | 100 | match pool sizes of both services |
| Backend DB pool (prod) | 20 | sized from the Phase 7 report |
| Deploy workflows | failing on every push | fix before relying on them for these phases |
| Backend WebSocket connections | no measured baseline | ~1–2 concurrent sockets per active app user (command + notification channels); Tomcat connector and thread pool must be sized for this, not only for REST |
| Backend REST capacity for app traffic | unknown | the plan sizes the device path; the app path (machine-list refresh, telemetry reads) needs its own measurement in Phase 0 and sizing from the Phase 7 report |
| nginx stream proxy idle timeouts | unverified | device connections pass through it (logs show `clientId=127.0.0.1`); nginx's own timeouts can silently kill long-idle device connections ahead of the gateway's `max-idle-timeout-ms` — align the two |
| `machine_commands` + `command_attempts` growth | unbounded | at 10K devices with schedules the audit tables grow steadily; decide on an archival/retention approach when the Phase 7 volume is known — not needed now, but not free forever |

**App-side capacity note:** the load test in Phase 7 measures device
traffic, not 10,000 concurrent apps. Before promising the app path, either
extend the load test with simulated API clients or measure real per-user
request rates in Phase 0 and extrapolate.

---

## Decisions needed from the owner

| # | Decision | Needed before |
|---|---|---|
| D1 | Approve closing the old stuck commands (data change, no notifications) | Phase 1 migration `V58` |
| D2 | Command timeout value (proposed 60 s, confirmed by Phase 0 timing: max observed reply 31.1 s in 30 days) | Phase 1 |
| D4 | Staging sized for the 10,000-device test | Phase 7 |
| D5 | Date for switching production to the Netty engine | Phase 6c |
| D8 | Delete the 12 existing "External Power Cut" items from users' notification lists (default: leave them) | optional, after Phase 0A |
| D9 | ~~Discard or replay the 45 dead-lettered messages~~ **Phase 0 finding changes the recommendation: replay them** — 42 are real device-confirmed completions that would move 41 of the 614 stuck commands to DONE with genuine data instead of assumption (§3.2) | after Phase 1 |
| D10 | Fix the audit-log persistence bug (P16) — it is still dropping COMMAND_ISSUE/LOGIN audit entries daily; small fix, big compliance value | Phase 1 (recommended: fold in, it touches the same result path) |

### Decisions already made

| # | Decision | Applies to |
|---|---|---|
| D3 | Drop the "Command Acknowledged" notification. One push per command, sent after the device confirms (or the failure push). | Phase 0A |
| D6 | No push notification for "External Power Cut", at any time. | Phase 0A |
| D7 | "External Power Cut" is also removed from the in-app notification list. The alarm stays visible to administrators as an alert record. | Phase 0A |

---

## Production deployment record — Phase 2 (2026-12-07)

**Preconditions verified before deploy:** DLQ replayed (45/45 messages, 40 commands completed with real device data, 614 → 574 open), V58-equivalent backfill executed manually via psql (`UPDATE 574` rows closed as TIMEOUT, silent), zero open commands remaining, zero per-machine duplicates. DLQ purged after verification.

**Deploy sequence (adapted for server memory constraint — 951 MB total RAM cannot run two JVMs):**
1. Smoke-boot with live service running was impossible (no free memory; smoke instance froze and risked OOM-killing production). **New process for this server: stop the backend first, verify-boot the new jar in the freed memory on port 18099 with consumers disabled, then swap.** Costs ~2 extra minutes of API downtime but never crash-loops production.
2. Verify-boot succeeded: `Started YantraGoApiApplication in 34.115 seconds`, **V59 migration applied successfully** (guard passed — zero duplicates).
3. Backend swapped and started: active, zero errors, API healthy (401 on secured endpoint, 400 on invalid login body), heartbeats flowing.
4. Gateway swapped and restarted: active, TCP ports 5001/5002 listening.
5. **Direct index verification**: duplicate open-command insert inside a rolled-back transaction was rejected with exactly `uq_machine_commands_one_open` — the constraint the backend maps to a clean 409. The one-open-command rule is now enforced by the database in production.

**Incident notes:** two failed smoke attempts preceded the deploy (env-file parsing, memory starvation) — neither touched the live service. Total API downtime during deploy ~5 minutes (deliberate stop-verify-start window); devices unaffected beyond a brief gateway restart.

**Operational note: `pkill -f`/`pgrep -f` patterns in ssh remote commands must use bracket-escaping (e.g. `verify-p2[.]jar`) — an unescaped pattern matches the ssh session's own bash process and kills the session mid-command. This cost time during the deploy.**

**Remaining:** push all commits to GitHub (note: push to main triggers deploy-production.yml — redeploys the same code, causing unnecessary downtime; consider skipping or accepting), mobile app release with Phase 2 409 handling.

---

## D10 completion record (2026-12-07)

The service-layer fix shipped with Phase 1 (`b640a85`): key parts are assigned
in `persistAuditLog` before `save()`. Production verification after deploy:
audit entries persist normally again (COMMAND_ISSUE, LOGIN, TOKEN_REFRESH rows
visible within minutes of the deploy; last "identifier of an instance" failure
timestamped before the deploy, zero since).

Remaining landmine removed in this change: the `@PrePersist onCreate` callback
itself is deleted from the `AuditLog` entity — it was dead in practice (the
service always pre-assigns the key) but silently corrupted the key for any
future writer that forgot. Without the callback, a missing key now fails loudly
on the not-null constraint instead of corrupting silently. Regression guard
added: `entity_hasNoPrePersistCallback` fails if anyone reintroduces a
key-mutating lifecycle callback.

---

## Phase 3 implementation record (2026-12-07) — complete, awaiting approval

Implemented per spec. Notable decisions beyond the literal spec text:

- **Untracked terminal frames** (scheduled commands, commands sent from
  another device): the spec's own acceptance test ("status flips without
  refresh") requires these to refresh the machine — the socket frame is the
  only completion signal the app ever gets for them. `applyStatusUpdate`
  therefore fires the terminal callback for terminal updates even when the
  command is not the tracked one. Duplicate redelivery of an untracked
  terminal frame can refresh twice (rare, harmless — invalidation is cheap
  and idempotent); tracked commands keep the strict exactly-once guarantee.
- **Refresh wiring extracted** as `refreshAfterCommandTerminal` so the
  provider definition and tests share one implementation and cannot drift.
- **Socket connection registry** (`connectedCommandSocketsProvider`) in its
  own file to avoid a circular import between the two providers. The
  controller tolerates container-teardown ordering when updating it.
- **Test schedule** is constructor-configurable (backoffSteps /
  steadyPollDelay / connectedPollDelay / jitter) — the schedule shape is
  unit-tested directly through `pollDelayFor` instead of slow fake clocks.

Verification: dart format on changed files; flutter analyze clean at 64
info-level lints (baseline 65, no errors/warnings); full flutter test
525/525 green including the page regression test (verified failing before
the wiring fix).

### Phase 3 pre-commit gap audit (2026-12-07)

One real gap found and fixed: the spec's removal list missed a fourth
duplicate-invalidation site — the FCM push handler in `app.dart`
(`setOnCommandEvent`) invalidated history/detail/list on top of calling
`applyStatusUpdate`, double-refreshing every push-delivered completion.
Now applies the status only, like the socket provider. Side note: a push
event with a null commandId no longer triggers any refresh (previously it
refreshed history) — the backend always includes the id for command
pushes, and the funnel cannot key without it.

Verified clean: interceptor chain preserves 429 responses to the poll
loop; no leftover references to the removed API; multi-machine and
back-to-back send edges resolve correctly through the untracked-terminal
path; worst-case poll count in the window is 11 (spec: at most 12); the
app-resume invalidations in `app.dart` are a legitimate separate concern
(foreground catch-up), not command-completion duplicates.

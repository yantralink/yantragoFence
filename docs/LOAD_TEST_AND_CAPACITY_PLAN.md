# Load Test and Capacity — Implementation Plan

Target: a measured answer to "how many app users and devices can YantraGO
serve", and a server size for the planned upgrade that is based on test
results instead of guesses.

Status: **plan only — nothing in this document has been built or run.**
Written 2026-12-14.

Rules that apply to every phase (from `AGENTS.md`):

- Rule 20: one phase at a time. After each phase: stop, report, wait for
  approval before the next.
- Rule 10: no temporary architecture. Anything added to the application for
  testing (for example configurable limits) must be a proper, tested change
  with production-safe defaults.
- **Load is never run against production.** Every run targets a separate
  test server with its own database, queue and secrets.

### How this relates to the command scaling plan

`docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md` Phase 7 already defines the
**device and command** load test (10,000 simulated devices, command bursts).
Its "App-side capacity note" says the app path is not covered. This document
covers that gap — **simulated app users** — and the shared parts both tests
need (test server, test data, measurements, report). The device scenarios
stay defined in that document and are run in Phase 4 here, once the test
environment exists.

---

## 1. What already exists

| Asset | Where | State |
|---|---|---|
| Device simulator (Concox V5, JT808, fencing) | `simulator/` | Built. README documents runs up to 10,000 devices. |
| Manual load-test workflow | `.github/workflows/load-test.yml` | Runs the simulator against `secrets.STAGING_HOST`. Devices only. |
| Staging deploy workflow | `.github/workflows/deploy-staging.yml` | Runs on every push to `main`, deploys to `secrets.STAGING_HOST`. **Not verified whether that is a separate server** (see D1). |
| Server build scripts | `infra/vultr/server-setup/single-server-setup.sh` and related | Not re-run since the server was built; whether they still produce a working server is unknown. |
| Seed data | `database/seeds/V1`–`V5` | A handful of sample rows. `infra/scripts/seed-db.sh` is deprecated (targets an old schema). |
| Prometheus + Grafana design | `infra/monitoring/` | Wired for dev/staging compose only. Backend and gateway already expose `/actuator/prometheus`. |
| App-user load tool | — | **Does not exist.** Main thing to build. |

---

## 2. Current state (measured 2026-12-14)

Read from the production server and the code. Nothing here was load-tested.

| Item | Value | Source |
|---|---|---|
| Users / machines / devices / organizations | 23 / 18 / 17 / 12 | production DB |
| Database size | 60 MB | `pg_database_size` |
| Server | 1 vCPU, 951 MB RAM | `nproc`, `free` |
| Memory available / swap in use | about 90 MB / about 720 MB | `free` |
| Disk | 23 GB, 64% used | `df` |
| JVM heap, each service | 256 MB (`-Xmx256m`) | systemd unit on the server |
| Thread cap per service | 953 (`TasksMax`) | systemd |
| Backend DB pool (prod) | 20 | `application-prod.yml` on the server |
| PostgreSQL `max_connections` | 100 | `show max_connections` |
| Tomcat threads / connections | not configured, framework defaults | `application.yml`, `application-prod.yml` |
| nginx workers × connections | 1 × 768 | `nginx.conf` (`worker_processes auto`, 1 vCPU) |
| Access token lifetime | 15 minutes | `application.yml` (`ttl: 900`) |
| Live sockets per phone | up to 4 (telemetry, location, command, notifications) | mobile socket providers |

### 2.1 Limits that will be reached before the hardware is

Found by reading the configuration today. None has been confirmed under
load; confirming them is part of the test. They are listed because some of
them cap the system at a few hundred users **regardless of server size**, so
a bigger server alone would not help.

Background: the port-443 stream proxy hides the client address, so nginx and
the backend see every user as `127.0.0.1`. Every "per IP" limit below is
therefore one limit shared by all users. (Fixing that is the PROXY-protocol
work, planned for the new server.)

| # | Limit | Value | Effect at scale |
|---|---|---|---|
| L1 | nginx `limit_req` on `/api/` | 10 requests/second, burst 20, keyed by client address | About 10 API requests/second for **all users together**. Not reached so far: no "limiting requests" entry in any of the 15 retained nginx error logs. |
| L2 | Backend token-refresh limit | 20/minute per IP (`RateLimitFilter`) | Each active user refreshes every 15 minutes, so about 300 continuously active users (20 × 15) use the whole allowance. |
| L3 | Backend login limit | 10/minute per IP | At most 10 logins per minute across all users. |
| L4 | Failed refresh logs the user out | `auth_interceptor.dart` clears stored tokens whenever a refresh fails, for any reason | Combined with L2, a refresh refused with 429 would sign the user out. Also applies to refreshes that fail during a deploy: 3 refresh calls received 502 during today's 15:05 UTC restart. Whether those users were actually signed out was not checked. |
| L5 | Backend shared-IP limit | 2,000/minute (stopgap set today) | About 33 requests/second for all users; L1 is lower and is reached first. |
| L6 | Backend per-user limits | 300 API requests/minute, 60 socket handshakes/minute | Per user, so they do not shrink as users grow. |
| L7 | nginx connections | 768 in one worker | Each app socket uses about 4 of them on the current path (stream proxy in and out, HTTPS in, backend out), shared with device connections on port 443. Estimate: on the order of 190 concurrent sockets, about 50 phones holding 4 each. |
| L8 | Memory | about 90 MB available, 720 MB in swap | No headroom on the current server. |
| L9 | Repo and server differ | Repo systemd unit sets `-Xmx512m`; the server runs `-Xmx256m` | A server rebuilt from the repo would not match production. Reconcile before building the test server. |

L1–L4 and L7 should be reviewed before the test regardless of its results;
they are cheap to change and the test should measure the system, not these
settings.

### 2.2 Request mix seen in production today

From the nginx access log for 2026-12-14 (00:01–16:23 UTC), app API calls
only. **Shape only, not a usage model:** it is one day, 23 users, and mostly
two test phones during an incident.

| Request | Calls |
|---|---:|
| `GET /api/v1/machines/{id}` | 342 |
| `GET /api/v1/locations/{id}` | 298 |
| `GET /api/v1/machines/{id}/telemetry/latest` | 276 |
| `GET /api/v1/geocoding/reverse` | 263 |
| `GET /api/v1/machines/{id}/schedule` | 242 |
| `GET /api/v1/machines` | 166 |
| `GET /api/v1/notifications/inbox/unread-count` | 129 |
| `GET /api/v1/auth/me` | 93 |
| `POST /api/v1/auth/refresh` | 32 |
| sessions, faults, battery-health, telemetry history (each) | 22–23 |
| `POST /api/v1/auth/login` | 11 |

So one visit to the machine details screen costs roughly five requests
(machine, location, latest telemetry, schedule, reverse geocoding), and
reverse geocoding — which calls an outside provider — is among the most
frequent calls.

---

## 3. Decisions needed from the owner

| # | Decision | Needed before | Recommendation |
|---|---|---|---|
| D1 | Is `STAGING_HOST` a separate server, and if so may it be used and resized? If it points at production, the staging workflow is deploying to production on every push. | Phase 1 | Confirm first. Use a new temporary server for the test either way, so staging stays usable. |
| D2 | Target to prove: registered users, devices, and how many users are active at the same moment at peak. | Phase 0 | Test in steps up to 10,000 devices (matches the command scaling plan) and 5,000 simultaneous app users. The peak share of users online at once is a business estimate; without one, report results per step and let the number be chosen later. |
| D3 | Budget and provider for temporary servers (test server plus a separate load-generator machine), billed by the hour. | Phase 1 | Same provider as production. **Prices have not been checked.** |
| D4 | Tool for simulating app users. | Phase 3 | k6 installed on the load-generator machine only (not a dependency of the app). Alternative: add a user-simulator to the existing Java `simulator/` module, which adds no new tool but needs timing and reporting written by hand. Confirm with a 10-user trial before committing. |
| D5 | Which server sizes to test. | Phase 1 | Two: one matching production (shows today's limit) and one candidate upgrade size (confirms the purchase). |
| D6 | Pass criteria (section 6). | Phase 4 | Proposed values are in section 6; they are starting points, not measured needs. |
| D7 | Change L1–L4 and L7 before testing, or test first with them as they are? | Phase 4 | Run once as-is to record today's real limit, then again with them adjusted. |

---

## 4. Phase overview

Sizes follow `AGENTS.md` (Small / Medium / Major). No calendar durations are
given: elapsed time depends mainly on D1–D3, on whether the server build
scripts still work, and on what the first runs reveal.

| Phase | Name | Touches | Size | Depends on |
|---|---|---|---|---|
| 0 | Decisions and baseline | nothing (read-only) | Small | – |
| 1 | Test environment | new temporary servers, `infra/` | Medium | 0, D1, D3, D5 |
| 2 | Test data | test server database | Medium | 1 |
| 3 | App-user load tool | new load scripts, backend (configurable limits) | Medium | 1, D4 |
| 4 | Test runs | test servers only | Medium | 2, 3, D6, D7 |
| 5 | Report and server sizing | this document | Small | 4 |
| 6 | Teardown | temporary servers | Small | 5 |

Phases 2 and 3 do not depend on each other and can be done in either order.

---

## 5. Phases

### Phase 0 — Decisions and baseline (read-only)

**Goal:** agree what is being proven and collect the production numbers the
later phases need.

- Get answers to D1–D3 and D5.
- From production, read-only: rows written per device per day in each
  time-series table (`location_history`, `voltage_readings`,
  `battery_readings`, `gsm_readings`); machines per user; users per
  organization.
- From the mobile code: every request and refresh interval for the list,
  details, map and notification screens, so the simulated user is built from
  the app's real behaviour and not from the one-day log in 2.2.
- Reconcile L9 (repo vs server systemd units).

**Output:** a "Phase 0 findings" section appended here. No changes anywhere.

### Phase 1 — Test environment

**Goal:** a server that behaves like production and can be loaded safely,
plus a separate machine to generate the load.

- Create the test server(s) per D5 and one load-generator machine. The
  generator must be separate: running it on the server under test would use
  the CPU and memory being measured.
- Build the test server with the existing setup scripts, including nginx and
  the port-443 stream proxy, so limits L1–L7 are present exactly as in
  production. Record every manual fix the scripts need and correct the
  scripts in the repo.
- Separate secrets: new JWT secrets and database password. No production
  secret, token or data is copied to the test server.
- Outbound providers off or stubbed: push (`NOTIFICATION_PUSH_ENABLED=false`),
  weather, and any mail/SMS provider. Reverse geocoding is replaced by a
  local stub that answers after a fixed delay — it is one of the most
  frequent calls, and the real provider must not receive test traffic.
- Firewall: only the load generator and the operator may reach the test
  server.
- Metrics: run Prometheus and Grafana from `infra/monitoring/` **on the
  load-generator machine**, scraping the test server's `/actuator/prometheus`
  endpoints, plus a system-metrics exporter for CPU, memory, swap and disk.

**Acceptance:** the backend reports health UP; one real phone build or a
manual API call can log in and open a machine; one simulated device connects
and its telemetry appears; a dashboard shows backend, gateway and system
metrics.

**Side benefit:** proof that production can be rebuilt from the repository.

### Phase 2 — Test data

**Goal:** a database with a realistic amount of data. An almost empty
database answers quickly no matter what, and would hide slow queries.

- A repeatable SQL script (not Flyway — test data must never ship as a
  migration) that creates organizations, users, customers, machines and
  devices at the D2 target, with device IMEIs matching the simulator's range
  (`start-imei` + index) so simulated devices are recognised.
- All test users share one known password, hashed with the backend's own
  encoder.
- Time-series history generated with the per-device daily volumes measured
  in Phase 0, into the correct monthly partitions. History depth is chosen
  from the disk budget and stated in the report.
- Notification inbox rows and command history per user in realistic numbers.

**Acceptance:** row counts per table recorded; the slowest queries behind the
list and details screens checked once with `EXPLAIN ANALYZE` and recorded as
the starting point.

### Phase 3 — App-user load tool

**Goal:** a program that behaves like many people using the app.

Each simulated user:

1. Logs in (or starts with a prepared token — see below).
2. Opens the machine list, then a machine's details: the same requests, in
   the same order and at the same intervals as the app (from Phase 0).
3. Opens the live connection to `/ws` with the `Authorization` header, sends
   STOMP `CONNECT`, subscribes to `/topic/telemetry/{machineId}`,
   `/topic/location/{machineId}`, `/topic/command/{machineId}` and
   `/user/queue/notifications`, with 10-second heartbeats as the app uses.
4. Waits like a person does, moves between screens, sometimes sends an ON or
   OFF command, and refreshes its token before the 15-minute expiry.

Other work in this phase:

- **Configurable limits (backend change, Small, with tests).** The login,
  refresh, shared-IP and per-user limits are constants in `RateLimitFilter`
  and `PostAuthRateLimitFilter`. Move them to configuration properties whose
  defaults equal today's values. Without this, L3 allows only 10 simulated
  logins per minute and a 1,000-user run could not start. Production
  behaviour does not change.
- Each run records, per request type: count, error count by status code,
  and response time at the 50th, 95th and 99th percentile; and for sockets:
  connect time, failed connects, dropped connections, and delay between a
  device sending telemetry and the subscribed user receiving it.
- A 10-user trial against the test server that passes before any larger run.

**Acceptance:** the 10-user trial produces a results file with all the
measurements above, and the numbers agree with the server-side metrics for
the same period.

### Phase 4 — Test runs

**Goal:** find where the system slows down and where it fails.

Each run: reset to the Phase 2 data, restart services, warm up, run, save
results and dashboards, review before deciding on the next run. A run is
stopped early once the pass criteria are clearly broken — there is no value
in 5,000 users if 500 already fail.

| Run | App users at once | Simulated devices | Length | Question |
|---|---|---|---|---|
| A. Check | 10 → 100 | 100 | 10 min | Does the test itself work end to end? |
| B. Steps | 100, 250, 500, 1,000, 2,000, 5,000 | 1,000 | 15 min per step | At which step do response times or errors break the criteria? |
| C. Limits as they are | as B | 1,000 | 15 min per step | Same as B with L1–L4 and L7 at production values: what is today's real ceiling? |
| D. Morning rush | 0 → peak in 2 min | 1,000 | 15 min | Many users opening the app together (logins, token refreshes, socket connects at once). |
| E. Server restart | steady, mid level | 1,000 | 20 min | Restart the backend mid-run: do all users reconnect with the new backoff without a storm, and is anyone signed out (L4)? |
| F. Endurance | about half the level that passed B | 1,000 | 2 hours | Slow problems: memory growth, connection leaks, growing tables. |
| G. Devices with users | level that passed B | 10,000 | 30 min | Do device traffic and app traffic slow each other down? |
| H. Device and command scenarios | — | 10,000 | per scenario | The six scenarios in Phase 7 of `COMMAND_SCALING_IMPLEMENTATION_PLAN.md`. Needs that plan's simulator extensions first. |

Runs B–G are repeated on the second server size (D5).

Run E matters because of this month's incident: reconnect behaviour was the
cause, and the fix has only been observed with two phones.

### Phase 5 — Report and server sizing

**Goal:** results the owner can act on.

Appended to this document:

- Per run: what passed, what failed, with the numbers.
- "The current server size handles about N app users at once and M devices
  within the criteria", stated separately with production limits as they are
  (run C) and with them adjusted (run B).
- The first limit reached in each case — setting, CPU, memory, database,
  connections — and what removing it costs.
- Recommended server size for the D2 target, and whether the database should
  move to its own machine.
- Proposed production values for the limits in 2.1 and the infrastructure
  checklist in the command scaling plan (heap, pool sizes, nginx
  connections, `TasksMax`).
- Which runs were not done, and why.

### Phase 6 — Teardown

- Export dashboards and results into the repo; destroy the temporary
  servers; confirm billing has stopped.
- Keep the build notes, data script and load scripts in the repo so the test
  can be repeated before the next large change and on the new server.

---

## 6. Pass criteria (proposed — decision D6)

Starting points, to be confirmed or replaced by the owner. They are not
derived from measurements.

| Measure | Proposed limit |
|---|---|
| API response time, 95th percentile | under 1 second |
| API response time, 99th percentile | under 3 seconds |
| Failed requests (5xx, timeouts) | under 0.1% |
| Requests refused by rate limits (429, 503) | none for a normally behaving user |
| Live connection: connect success | above 99.5% |
| Live update delay (device send → user receives), 95th percentile | under 5 seconds |
| Users signed out unexpectedly | none |
| Server memory | no swap growth during the run |
| Queues (RabbitMQ) | return to near empty within 1 minute after load stops |

Command timing criteria are those in Phase 7 of the command scaling plan.

---

## 7. Safety rules

- The load tool refuses to start unless the target host is on an explicit
  allow-list that contains only test servers.
- No production data, tokens or secrets on the test servers; no test data in
  production.
- Outbound providers stubbed or disabled on the test server before any run.
- The production watchdog and its Telegram configuration are not installed on
  test servers.
- Temporary servers are destroyed in Phase 6; their cost is checked at the
  end of each working session while they exist.

---

## 8. Not in scope

- Fixing what the test finds. Each finding becomes its own change, planned
  and approved separately.
- PROXY protocol (real client addresses) — planned for the new server. The
  test records how the shared-address limits behave without it.
- Merging the four app sockets into one. Run B gives the number that shows
  whether this is worth doing.
- Admin web load.

---

## 9. What is not known today

- Whether `STAGING_HOST` is a separate server (D1).
- Whether the setup scripts still build a working server.
- Hourly cost of the temporary servers (D3).
- How many users are active at the same moment at peak (D2).
- Whether k6 handles this app's STOMP-over-WebSocket flow without extra work
  (settled by the 10-user trial in Phase 3).
- Whether a GitHub-hosted runner can hold 10,000 simulated device
  connections, as `load-test.yml` assumes; the load-generator machine is the
  fallback.
- Everything in section 2.1 is from configuration, not from a test.

---

## 10. Results

To be appended after Phase 0 (findings) and Phase 5 (report).

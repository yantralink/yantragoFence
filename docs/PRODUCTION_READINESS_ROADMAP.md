# Production Readiness Roadmap

Status: living document — updated as items complete.
Last updated: 2026-12-14.

This document is the single place that tracks what has been done to make
YantraGO ready for user growth, what remains, in what order, and what
decisions are waiting on the owner. It collects threads from three plans:

- `docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md` — device/command scaling
- `docs/LOAD_TEST_AND_CAPACITY_PLAN.md` — the load test (not started)
- The December 2026 reconnect-storm incident response (this document, §1)

Rules: rule 20 applies — one phase at a time, stop for approval after each.

---

## 1. Completed work (December 2026)

The week started with users seeing "something went wrong" on the machine
details screen. Root cause chain: an nginx mis-route (`/ws` vs `/ws/`) broke
every WebSocket handshake; the app retried every 5 seconds per socket
(4 per phone) with tokens it never refreshed; the port-443 stream proxy
hides client IPs so all users share one rate-limit bucket; the retry storm
exhausted it and real API calls were rejected with 429.

| Item | State | Reference |
|---|---|---|
| Battery logic remap: charging at 60%, fault narrowed to 0/20/40% | Done, deployed, in release `android-apk-130` | commit `6fc1cb0` |
| nginx `/ws` trailing-slash fix (server + repo) | Done, live | commit `0a48a7c` |
| STOMP subscribe authorization fixed (session-attributes context) | Done, deployed | commit `cdd673a` |
| Rate limiting reworked: per-user 300/min API, separate 60/min WS bucket, shared-IP stopgap 2000/min, WS exempt from IP bucket | Done, deployed | commit `cdd673a` |
| Mobile socket fixes: proactive token refresh, app-wide serialized refresh, exponential backoff (5s→5min), library auto-reconnect disabled, zombie-client guard, missing error/done handlers, retry instead of silent death | Done, in release `android-apk-131` | commit `2dc7360` |
| Health check fix: push-delivery counts recent failures, not all-time | Done, deployed — `/actuator/health` UP | commit `d3a25be` |
| Watchdog: 6 checks every 5 min, Telegram alerts, cooldowns, recovery messages; memory flapping fixed (recover below 80%) | Done, live on server | commit `beefe5b`, `71abfad` |
| External uptime monitoring (UptimeRobot) | Done — set up by owner | — |
| Verification: handshake rejections stopped, zero subscribe denials, zero rate-limit blocks after fixes | Verified in production logs, 2026-12-14 | — |

### Known limitations accepted this week

- Shared-IP limit values are stopgaps until PROXY protocol (§3).
- The four app sockets are not yet merged into one (§5).
- Memory pressure on the server is chronic (watchdog reminds every 12h)
  until the server upgrade (§2).

---

## 2. Next: load test → server upgrade → full monitoring

Order matters: the load test produces the numbers that size the server;
the new server is where full monitoring and the PROXY protocol land.

| # | Task | Depends on | Reference |
|---|---|---|---|
| 2.1 | **Load test** — answers "how many users/devices" with measurements; finds the next bottleneck in rehearsal | Owner decisions D1–D3 in the plan | `docs/LOAD_TEST_AND_CAPACITY_PLAN.md` |
| 2.2 | **Server upgrade** — size from the load test report; decide whether the database moves to its own machine; apply the infrastructure checklist (heap, pool sizes, nginx connections, `TasksMax`) | 2.1 | checklist in `COMMAND_SCALING_IMPLEMENTATION_PLAN.md` |
| 2.3 | **Full monitoring** — Prometheus + Grafana (design exists in `infra/monitoring/`), dashboards and history; the small watchdog then retires; UptimeRobot stays forever | 2.2 | `infra/monitoring/` |

---

## 3. PROXY protocol (real client IPs)

Repairs the port-443 stream proxy path so nginx and the backend see each
user's real address. Removes the shared-limit stopgaps and restores genuine
per-user/per-IP protection. Deliberately scheduled for the new server: the
same path carries device (fence machine) connections, so it needs careful
simulator testing first — see the gateway-side risk in
`docs/LOAD_TEST_AND_CAPACITY_PLAN.md` §2.1 and the stream-proxy entry in the
command scaling plan's infrastructure checklist.

Depends on: 2.2. Should ship with the nginx PROXY-protocol sender, gateway
PROXY header parsing, and backend `TrustedProxyResolver` review.

---

## 4. Command scaling plan — remaining phases

`docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md` has implementation records
through Phase 3. Before device count grows, review status of:

| Phase | Subject | Last known state |
|---|---|---|
| 4 | Faster result processing | no completion record in the document |
| 5 | Gateway dispatch resilience | no completion record |
| 6 | Non-blocking device connections (Netty) — the only phase that changes how every device connects | no completion record |
| 7 | Device/command load test | folded into this roadmap's load test (run H) |

Open owner decisions in that plan: D1, D2, D4, D5, D8, D9 (see its
"Decisions needed" table).

---

## 5. Efficiency and polish (not urgent)

| Item | Note |
|---|---|
| One shared WebSocket connection per phone instead of four | Battery/data/server-load saving; the load test quantifies how much it is worth. Needs an app release. |
| Audit table growth | `machine_commands` + `command_attempts` grow forever; decide archival/retention once the load test shows volumes. |
| Deploy workflow path filters | Pushes that only change docs/infra still rebuild and restart the production backend (minutes of downtime each time). Restrict `deploy-production.yml` to relevant paths or make it manual. |
| `STAGING_HOST` verification | If it points at production, the staging workflow is deploying to production on every push. Confirm and correct. Also decision D1 of the load test plan. |
| Telegram bot token rotation | The token was exposed in a chat screenshot; rotate with @BotFather (`/revoke`) and update `/etc/yantrago-watchdog.conf` on the server. |
| Review of shared-address limits before growth | nginx `limit_req` (~10 r/s for all users), login 10/min, refresh 20/min shared across users, sign-out on failed refresh — listed with analysis in `docs/LOAD_TEST_AND_CAPACITY_PLAN.md` §2.1. Cheap to change; worth doing before user growth regardless of the test. |

---

## 6. Decision register (owner)

| # | Decision | Blocks |
|---|---|---|
| R1 | Is `STAGING_HOST` a separate server? May it be used/resized for load testing? | load test Phase 1 |
| R2 | Target numbers: registered users, devices, peak simultaneous users | load test Phase 0 |
| R3 | Budget/provider for temporary test servers | load test Phase 1 |
| R4 | Which server sizes to test (recommendation: current size + candidate upgrade) | load test Phase 1 |
| R5 | Pass criteria for the load test (proposals in the plan §6) | load test Phase 4 |
| R6 | Test with limits as-is first, or adjust first (recommendation: both — see plan D7) | load test Phase 4 |
| R7 | Timing of the server purchase | after load test report |
| R8 | Command scaling decisions D1–D9 (in that plan) | see that plan |

---

## 7. References

- `docs/LOAD_TEST_AND_CAPACITY_PLAN.md` — load test implementation plan
- `docs/COMMAND_SCALING_IMPLEMENTATION_PLAN.md` — device/command scaling
- `infra/monitoring/watchdog/README.md` — watchdog operations
- `infra/monitoring/` — Prometheus/Grafana design (activate at server upgrade)
- Releases: `android-apk-130` (battery logic), `android-apk-131` (socket fixes)

# SIM Expiry Date — Implementation Plan

**Status:** Draft for product/architecture approval  
**Created:** 08 December 2026  
**Scope:** Show `SIM Expire: <date>` on the mobile **Machine List** card instead of `Last connected`, persist an initial one-year SIM validity date derived from the machine's first assignment date, provide an admin-portal renewal flow so the latest purchased plan date is shown to the machine user, and enable expiry reminder notifications for both initial validity and renewals.

This is a production feature. Follow `AGENTS.md` rule 20: implement one phase at a time, stop after each phase, and wait for user approval before starting the next phase.

---

## 1. Requirement

On the mobile Machine List screen, each machine card currently shows:

- Left metadata label: `Last connected`
- Left metadata value: relative time from `machine.lastSeenAt`

Change that left metadata item to:

- Label: `SIM Expire`
- Value: the machine's SIM expiry date

Initial business rule:

> When a machine is first assigned to a customer, if that machine's device does not already have SIM validity, set the SIM expiry date to the first assignment date plus one calendar year. Later reassignment does not reset this date.

Example:

- First machine assignment: `08/12/2026`
- Initial SIM expiry date: `08/12/2027`

Renewal rule:

- Once a recharge exists with `valid_until`, that renewal may advance the current SIM expiry date.
- A recharge must never reduce the existing validity. The effective expiry is the later of the initial complimentary expiry and the maximum valid recharge expiry.
- `recharges` remains the audit/history table; the device row holds the current effective expiry date used by list/detail queries and expiry detection.

Admin renewal requirement:

- The admin portal must provide a **Renew Plan** action for a machine.
- When the customer buys the plan for the next year, the admin records that renewal in the portal.
- After a successful renewal, the latest expiry date must be returned by the backend and shown in the mobile app for that machine.
- The renewal flow must not change machine assignment, command handling, TCP/device communication, location, or alert-rule behavior.

Expiry reminder requirement:

- Customers/admins must receive SIM expiry reminder notifications for the initial complimentary year, not only for paid renewals.
- Existing reminder milestones are used unless changed later: 7 days, 3 days, 1 day before expiry, and on expiry day.
- Renewal must move reminders to the new expiry date and resolve/cancel reminders for the old expiry cycle.
- This must be implemented without creating fake zero-amount recharge rows for the initial complimentary year.

---

## 2. Current state

### Mobile

- `mobile/lib/features/machines/widgets/machine_card.dart`
  - Uses `l10n.lastConnectedLabel`.
  - Uses `relativeTime(l10n, machine.lastSeenAt)`.
- `mobile/lib/models/machine.dart`
  - Has `lastSeenAt`, `simNumber`, and `customerId`.
  - Does not expose SIM expiry.
- `mobile/lib/core/utils/date_utils.dart`
  - Existing `AppDateUtils.formatDate()` uses `dd MMM yyyy`.
- `lastConnectedLabel` is also used on `machine_detail_page.dart`; do not remove that key. Only the Machine List card changes.

### Backend

- `backend/src/main/java/com/yantrago/api/dto/machine/MachineDto.java`
  - No SIM expiry field.
- `backend/src/main/java/com/yantrago/api/model/Device.java`
  - Owns `simNumber`; this is the correct entity for SIM validity.
  - No current expiry field.
- `backend/src/main/java/com/yantrago/api/model/Recharge.java`
  - Has `validUntil`; this is recharge history, not a cheap current-state field.
- `backend/src/main/java/com/yantrago/api/service/RechargeService.java`
  - Creates recharge rows but does not currently update a device-level effective expiry.
  - It resolves `organization_id` only from the caller tenant context, so the machine-scoped renewal flow must explicitly use the machine/device organization after tenant validation; otherwise super-admin renewal cannot work correctly.
- `backend/src/main/java/com/yantrago/api/service/ExpiryDetectionScheduler.java`
  - Already creates `SIM_EXPIRY` alerts from `recharges.valid_until`.
  - It will not see the initial complimentary one-year validity unless Phase 4 aligns it with the device expiry field.
- Machine assignment exists in two paths:
  - `MachineService.assignMachineToCustomer()`
  - `CustomerService.createCustomer()/assignMachineToCustomer()`
- Any implementation must update both paths or extract shared assignment logic.

### Admin web

- `admin-web/src/app/(admin)/machines/page.tsx` is the organization-admin machine list and assignment page.
  - It currently shows Machine ID, Name, IMEI, Customer, Status, and Assign/Unassign actions.
  - It has no SIM expiry column and no renewal action.
- `admin-web/src/app/super-admin/machines/page.tsx` is inventory management.
  - Do not mix the renewal feature into inventory CRUD unless explicitly requested.
- No admin-web page currently calls `/recharges`.
- The safest integration point is the organization-admin Machines page plus a small reusable renewal dialog/component. Do not redesign the page or alter assign/unassign behavior.

### Database

- `devices` has `sim_number` but no expiry column.
- `recharges` already stores `valid_until`.
- Latest migration is `V59`; the next migration should be `V60` even though `V58` does not exist.
- `database/migrations/` is the source of truth. `backend/src/main/resources/db/migration/` is generated/copied by `backend/build.gradle.kts`; do not edit copied files directly.

---

## 3. Decisions to confirm before Phase 1

Defaults below are recommended. Confirm or change them before implementation.

| ID | Decision | Recommended default |
|---|---|---|
| D1 | Display label and date format | **Confirmed:** label `SIM Expire`; date via existing `AppDateUtils.formatDate()` (`08 Dec 2027`). |
| D2 | Date type | Store a date-only value: `devices.sim_expiry_date DATE`. The business rule is calendar-day based, not an exact instant. |
| D3 | Assignment-date timezone | Use the existing product-facing `Asia/Kolkata` calendar date when deriving/displaying the date, so a machine first assigned on `08/12/2026` IST expires on `08/12/2027`. |
| D4 | Initial validity start date | **Confirmed:** use the machine's first assignment timestamp (`machine_assignments.assigned_at`) plus one year. Do not use `customer.created_at` for new assignments. |
| D5 | Reassignment | **Confirmed:** do not reset or extend `sim_expiry_date`; SIM validity belongs to the physical SIM/device, not the customer relationship. |
| D6 | Renewal path | Use the existing `recharges` API/data model. Do not create a fake zero-amount recharge for the initial one-year validity. |
| D7 | Admin renewal UI | **Confirmed in scope:** add renewal only to the organization-admin Machines page. Do not change super-admin inventory CRUD or unrelated admin pages. |
| D8 | Renewal input | Record an actual recharge: positive amount, currency (`INR` default), provider/plan optional, and expiry date required. Amount is required because `recharges.amount` is currently non-null. |
| D9 | Renewal date entry | **Confirmed:** manual date only. Admin enters the exact purchased plan end date. The system does not auto-calculate or extend by one year, but backend still rejects past dates and expiry downgrades. |
| D10 | Expiry reminders | **Confirmed in scope:** enable reminder notifications for initial validity and renewals using existing milestones `7,3,1,0` days. |

Leap-year rule: use normal calendar-year addition. `29/02/2028 + 1 year = 28/02/2029`.

---

## 4. Proposed architecture

### 4.1 Source of truth

Use two concepts deliberately:

1. `recharges`
   - Historical event/audit table.
   - Every actual paid/renewal recharge stays here.
2. `devices.sim_expiry_date`
   - Current effective expiry date for the device's SIM.
   - Set initially from the machine's first assignment date + 1 year.
   - Advanced from the maximum non-null `recharges.valid_until` whenever a recharge is recorded, but never moved backward.

Do not create an initial zero-amount recharge only to make expiry detection work. That would pollute recharge reports and financial history.

### 4.2 Assignment behavior

When a machine is assigned to a customer:

- Load the bound `Device`.
- If `device.sim_expiry_date IS NULL`, set it to the machine's earliest recorded assignment date plus one calendar year. For a first assignment this is the current `assigned_at`; for a reassignment the earlier date must be retained so validity is not reset.
- If `device.sim_expiry_date` already exists, keep it.
- If any recharge exists, the derived maximum `valid_until` wins only when it is later than the initial date; validity must never be reduced by a recharge record.

When a machine is unassigned:

- Do not clear `sim_expiry_date`; the SIM's purchased validity does not disappear.

When a machine is reassigned:

- Do not reset `sim_expiry_date` under D5.

### 4.3 API contract

Add to `MachineDto`:

```json
{
  "simExpiryDate": "2027-12-08"
}
```

Type mapping:

- Java: `LocalDate`
- PostgreSQL: `DATE`
- Dart: `DateTime?` parsed from `YYYY-MM-DD`

Null means no expiry is known. The mobile card should show the existing localized `valueNotAvailable` value.

No mobile/client request body may set `organizationId`, `customerId`, or SIM expiry. Existing JWT/RBAC/tenant isolation remains unchanged.

### 4.4 Renewal flow

Add a machine-scoped renewal endpoint instead of asking the admin portal to know or submit a device UUID:

`POST /api/v1/machines/{machineId}/sim-renewals`

`validUntil` in this machine-scoped request is date-only (`YYYY-MM-DD`) because the admin is selecting a plan end date, not an exact timestamp.

Request example:

```json
{
  "amount": 499.00,
  "currency": "INR",
  "provider": "JIO",
  "planName": "1 Year SIM Plan",
  "validUntil": "2028-12-08"
}
```

Response example:

```json
{
  "rechargeId": "8f0d6f14-6f26-4f70-8a67-0cf5f4e1a210",
  "machineId": "5efb76d2-cf6b-4f5f-ae12-bf6a5f93d111",
  "previousSimExpiryDate": "2027-12-08",
  "simExpiryDate": "2028-12-08"
}
```

Backend flow, in one transaction:

1. Authenticate the caller and require `recharge:write` or `SUPER_ADMIN`.
2. Load the machine and enforce tenant isolation. Org admins/operators can renew only machines in their JWT organization; super admin can renew across tenants.
3. Load and lock the bound device row for update so two simultaneous renewals cannot overwrite each other.
4. Validate input with a proper DTO and Bean Validation:
   - `amount` required and greater than zero for a purchased renewal;
   - `currency` defaults to `INR`;
   - `validUntil` required and must be a future date;
   - if current expiry is still in the future, `validUntil` must be after that current expiry, so an accidental downgrade is rejected.
5. Insert a row in `recharges` using the machine/device `organization_id` from the database. Never use `organizationId` from the request body.
6. Advance `devices.sim_expiry_date` from the maximum non-null `recharges.valid_until` in the same transaction, while never moving it backward from the initial complimentary validity.
7. Return the previous and new expiry dates. Log `machineId`, `deviceId`, `rechargeId`, and the date change. Do not log secrets or tokens.

Renewal date-entry conversion must be centralized in `SimValidityService` because `recharges.valid_until` is timestamp-based while `devices.sim_expiry_date` is date-only. Treat the selected `validUntil` date as valid through the end of that calendar date in the approved customer-facing timezone, convert it consistently for the existing timestamp column, and never allow the exact time of day to affect the customer-visible date.

Keep the existing `/api/v1/recharges` API backward compatible. It may internally reuse the same validity-recalculation logic, but do not remove it or change its response shape as part of this feature.

Admin-portal flow:

1. Admin opens **Machines**.
2. The machine row shows the current SIM expiry date and a **Renew Plan** action.
3. Admin clicks **Renew Plan** and sees machine ID, machine name, SIM number, and current expiry as read-only context.
4. Admin manually enters the exact purchased plan end date in `validUntil`; the form does not auto-calculate or auto-extend the date.
5. Admin enters the actual plan amount and optional provider/plan details, then confirms.
6. On success, only the machines query is invalidated/refetched. The row now shows the latest expiry.
7. The mobile app receives the new date through the existing machine-list API the next time the list is fetched/refreshed. No WebSocket, push, command, or TCP flow is added or changed.

---

## 5. Phase overview

| Phase | Name | Size | Deliverable | Depends on |
|---|---|---:|---|---|
| 0 | Product decisions | Small | D1–D10 confirmed | — |
| 1 | Backend expiry persistence and renewal API | Medium | `simExpiryDate` in machine API plus machine-scoped renewal endpoint | Phase 0 |
| 2 | Admin portal renewal UI | Medium | Admin can renew a plan and see latest expiry | Phase 1 |
| 3 | Mobile Machine List display | Medium | Card shows SIM expiry instead of Last connected | Phase 1 |
| 4 | SIM expiry alert alignment | Medium | Initial validity and renewals participate in existing SIM_EXPIRY scheduler | Phase 1 |

Phases 1–4 are all required for the approved feature scope. Phases 1–3 deliver the visible admin/mobile flow, and Phase 4 delivers the required expiry reminder notifications using the same expiry date.

---

## 6. Phase 0 — product decisions

### Goal

Freeze the business semantics before code is written.

### Confirmed decisions

1. Mobile label: `SIM Expire`.
2. Date format: `08 Dec 2027` using the existing app date formatter.
3. Reassignment must not reset SIM expiry.
4. Renewal uses a manually entered plan end date; no automatic one-year calculation in the admin form.
5. Expiry reminder notifications are in scope.

### Acceptance criteria

- D1–D10 are confirmed in this document.
- Phase 0 is complete; implementation may start at Phase 1 after user approval.

---

## 7. Phase 1 — backend expiry persistence and renewal API

### Goal

Persist the current effective SIM expiry date, expose it through the existing machine list/detail API, and provide the machine-scoped renewal endpoint required by the admin portal.

### Database changes

Create `database/migrations/V60__device_sim_expiry_date.sql`:

- Add `devices.sim_expiry_date DATE`.
- Backfill current expiry as the later of: (a) the maximum non-null `recharges.valid_until` converted to the approved calendar date, and (b) the earliest recorded `machine_assignments.assigned_at` date plus one year.
- For legacy assigned rows with no assignment-history row, use the assigned customer's creation date only as a best-effort migration fallback for part (b). Unassigned devices remain null unless recharge history exists.
- Add a non-unique index only if queries need it after Phase 4; do not add indexes preemptively for the list API.

Do not make the column `NOT NULL`: unassigned inventory can legitimately have no expiry.

### Backend changes

- `Device.java`
  - Add `LocalDate simExpiryDate`.
- Add a small service, e.g. `SimValidityService`, to keep this logic in one place:
  - `initializeForFirstAssignment(Machine machine, MachineAssignment assignment)` — uses the earliest assignment timestamp for that machine, not the customer's creation date
  - `refreshFromRecharges(UUID deviceId)` or equivalent
  - `recordRenewal(Machine machine, SimRenewalRequest request)` — validates, writes recharge history, and updates current expiry transactionally
- `MachineService.assignMachineToCustomer()`
  - Initialize expiry when null.
- `CustomerService.assignMachineToCustomer()`
  - Initialize expiry when null, or refactor both assignment paths to use one shared assignment helper.
  - Do not duplicate contradictory rules.
- `MachineController`
  - Add `POST /api/v1/machines/{machineId}/sim-renewals` with `@PreAuthorize("hasAuthority('recharge:write') or hasRole('SUPER_ADMIN')")`.
  - Use `SimRenewalRequest`/`SimRenewalResponse` DTOs; do not expose or require `deviceId` in the admin-portal flow.
- `RechargeService.createRecharge()`
  - After saving a recharge, advance `devices.sim_expiry_date` from the maximum non-null `valid_until` without moving it backward.
  - Keep the operation in the same transaction.
  - Preserve the existing `/api/v1/recharges` contract; any internal refactor must not break existing callers.
- `MachineDto`
  - Add `simExpiryDate` and populate it from the bound `Device`.

### Security and validation

- Keep existing `/api/v1/machines` read authorization unchanged.
- Renewal requires `recharge:write` or `SUPER_ADMIN`.
- Keep tenant isolation based on JWT organization, never request body.
- For super admin, write the recharge with the machine/device organization loaded from the database; do not require or trust an organization in the request.
- `simExpiryDate` is server-derived only.
- Validate renewal input with `@Valid`; reject past dates and accidental expiry downgrades.
- Lock the device row while recording renewal to prevent concurrent renewals from overwriting each other.
- Log assignment/recharge updates with `machineId`, `deviceId`, `rechargeId`, `customerId`; never log secrets.

### Backend tests

Add/update JUnit 5 tests for:

- First machine assignment on `2026-12-08` produces `2027-12-08`, even if the customer record is older.
- Existing `sim_expiry_date` is not reset by reassignment.
- Machine with no customer/device expiry returns `simExpiryDate: null`.
- Later recharge `valid_until` advances the initial date.
- Multiple recharges use the maximum `valid_until`, but never below the initial complimentary expiry.
- Recharge with `valid_until = null` does not clear expiry.
- A recharge whose `valid_until` is earlier than the current expiry does not move the expiry backward.
- Machine-scoped renewal creates exactly one `recharges` row and updates `devices.sim_expiry_date` in the same transaction.
- Renewal response contains previous and new expiry dates.
- Renewal to a later `validUntil` advances the effective expiry; an expired machine can be renewed to any valid future date.
- Renewal with a past date or an expiry downgrade is rejected.
- Concurrent renewals cannot lose the later expiry.
- Org admin cannot renew another tenant's machine; super admin renewal writes the machine's organization ID.
- Leap-day first assignment produces `28/02` of the next non-leap year.
- Tenant guard still prevents cross-tenant access.
- Machine list DTO serialization includes `simExpiryDate`.

### Phase 1 acceptance criteria

- Flyway migration applies cleanly.
- Existing assigned machines have an expiry date after backfill where customer data exists.
- `GET /api/v1/machines` includes `simExpiryDate`.
- `GET /api/v1/machines/{id}` includes the same date.
- `POST /api/v1/machines/{machineId}/sim-renewals` creates recharge history and returns the new effective expiry.
- Existing machine assignment, machine status, command, telemetry, and gateway tests remain unaffected.
- Backend tests pass.

### Implementation prompt

```text
Implement Phase 1 of docs/SIM_EXPIRY_DATE_IMPLEMENTATION_PLAN.md only. Add devices.sim_expiry_date via V60 migration, expose simExpiryDate in MachineDto, initialize it from the machine's first assignment date + 1 year on both assignment paths, advance it from maximum recharges.valid_until without moving it backward, add the machine-scoped POST /api/v1/machines/{machineId}/sim-renewals endpoint with validation/tenant isolation/transactional device update, and add the backend tests listed in the plan. Preserve existing /api/v1/recharges behavior and do not touch TCP, command, or mobile code. Follow AGENTS.md. Stop after Phase 1 and report verification results.
```

---

## 8. Phase 2 — admin portal renewal UI

### Goal

Give organization admins a focused **Renew Plan** action on the existing Machines page so they can record the customer's purchased plan and immediately see the latest expiry date.

### Admin-web changes

Keep this phase tightly scoped. Do not redesign the Machines page and do not touch super-admin inventory, customer management, command pages, maps, alerts, authentication, or navigation.

- Update only `admin-web/src/app/(admin)/machines/page.tsx` for table integration.
  - Add optional `simExpiryDate?: string` to the page-local `Machine` interface.
  - Add a `SIM Expire` column.
  - Add a `Renew Plan` action for machines that can be renewed.
  - Preserve the existing Assign/Unassign behavior exactly.
- Add a small reusable component, for example `admin-web/src/components/machines/renew-sim-plan-dialog.tsx`, so `page.tsx` does not grow into a large mixed-purpose file.
- The renewal dialog shows read-only context:
  - Machine ID
  - Machine name
  - SIM number
  - Current expiry date
- Input fields:
  - `amount` — required, numeric, greater than zero for a purchased renewal
  - `currency` — default `INR`
  - `provider` — optional
  - `planName` — optional, default can be `1 Year SIM Plan`
  - `validUntil` — required date input
- `validUntil` is manually entered by admin. Do not auto-calculate or auto-extend it. Client-side validation may prevent obvious mistakes, but backend validation remains authoritative.
- Submit to `POST /machines/{machineId}/sim-renewals` through the existing `apiClient`.
- On success:
  - close/reset only the renewal dialog;
  - invalidate only the `['machines']` query;
  - show a normal success/error message in the existing page style.
- Do not change `apiClient`, auth storage, routing, assign/unassign mutations, or any global admin-web behavior.
- Backend authorization is the real access control. If role information is already reliably available, the button may be hidden for read-only users, but never treat frontend hiding as security.

### Verification commands

From `admin-web/`:

```powershell
npm run type-check
npm run build
```

If `next lint` is supported in the current Next.js setup, also run:

```powershell
npm run lint
```

### Phase 2 acceptance criteria

- Organization admin can open the Machines page and see the current SIM expiry date.
- Admin can click **Renew Plan**, enter the purchased plan details, and submit successfully.
- When admin manually enters the later purchased plan end date, the visible date advances correctly and existing validity is never reduced.
- After success, the machine row displays the new expiry date without a full manual page reload.
- Validation errors are user-readable and do not create partial renewal state.
- Assign/Unassign and all other admin pages behave exactly as before.
- TypeScript compilation and production build pass.

### Implementation prompt

```text
Implement Phase 2 of docs/SIM_EXPIRY_DATE_IMPLEMENTATION_PLAN.md only. Add the Renew Plan UI to the organization-admin Machines page, with a small renewal dialog component, manual plan-end-date entry per D9, API integration with POST /machines/{machineId}/sim-renewals, and minimal query invalidation. Do not touch super-admin inventory, authentication, navigation, commands, maps, alerts, or assign/unassign behavior. Run the verification commands in the plan. Stop after Phase 2 and report verification results.
```

---

## 9. Phase 3 — mobile Machine List display

### Goal

Replace the card's `Last connected` metadata item with `SIM Expire` and the API-provided date.

### Mobile changes

- `mobile/lib/models/machine.dart`
  - Add `final DateTime? simExpiryDate`.
  - Parse `json['simExpiryDate']` as a date-only value.
  - Keep it optional for backward compatibility.
- `mobile/lib/features/machines/widgets/machine_card.dart`
  - Replace only the left `MachineMetadataItem`.
  - Keep the right-side location metadata unchanged.
  - Use the clock icon unless a better approved icon exists.
- Localization:
  - Add `simExpiryLabel` to `app_en.arb`, `app_hi.arb`, and `app_mr.arb`.
  - Keep the same key order and `@key` metadata as English.
  - Run `flutter gen-l10n`; do not hand-edit generated files.
- Keep `lastConnectedLabel` because Machine Details still uses it.

### Mobile tests

Update/add tests for:

- Card shows `SIM Expire`/approved localized label.
- Card shows the backend date.
- Card does not show `Last connected` on the Machine List card.
- Null expiry shows `Not available`/localized equivalent.
- Hindi and Marathi catalogs contain the new key.
- Existing machine detail `Last connected` behavior remains unchanged.
- Update affected widget/golden tests only if the visual output intentionally changes.

### Verification commands

From `mobile/`:

```powershell
D:\flutter\bin\flutter gen-l10n
D:\flutter\bin\dart format lib\models\machine.dart lib\features\machines\widgets\machine_card.dart <changed test files>
D:\flutter\bin\flutter analyze
D:\flutter\bin\flutter test
```

Format only files changed by this feature. Existing baseline: 65 info-level lints, no errors or warnings.

### Phase 3 acceptance criteria

- Machine List card shows `SIM Expire` and a date.
- `Last connected` no longer appears on the list card.
- Machine Details still shows `Last connected` if that screen currently does.
- App handles old backend responses where `simExpiryDate` is absent.
- Analyze and tests pass.

### Implementation prompt

```text
Implement Phase 3 of docs/SIM_EXPIRY_DATE_IMPLEMENTATION_PLAN.md only. Add simExpiryDate to the Flutter Machine model, replace the Machine List card's Last connected metadata with SIM Expire, add the required l10n keys in en/hi/mr, regenerate localization, and update/add tests. Use the verification commands in the plan. Stop after Phase 3 and report verification results.
```

---

## 10. Phase 4 — SIM expiry alert alignment

### Goal

Make initial one-year validity and later renewals participate in the existing `SIM_EXPIRY` notification flow.

### Backend changes

- Update `ExpiryDetectionScheduler` so expiry state syncs from current `devices.sim_expiry_date`, not only new `recharges` rows.
- When a device's effective expiry advances:
  - resolve stale unresolved expiry cycles for that device;
  - resolve any open `SIM_EXPIRY` incident as renewed;
  - create/evaluate the new expiry cycle.
- Preserve multi-instance-safe claiming and one-alert-per-cycle behavior.
- Revisit the current renewal check. It compares `recharges.recharged_at > valid_until`, which is not a correct “newer recharge” test; use the previous/current expiry cycle instead.
- Keep `recharge_id` nullable in `expiry_detection_state`; initial validity has no recharge row.
- Use the same approved timezone/date semantics as D3.

### Backend tests

Add/update scheduler tests for:

- Initial `sim_expiry_date` creates an expiry state even without a recharge.
- Milestones fire at configured days.
- A recharge that extends expiry resolves the old cycle and open alert.
- Expired date resolves correctly.
- Scheduler restart does not duplicate alerts.
- Two app instances cannot double-fire due to row claiming.
- No expiry date produces no expiry state.

### Phase 4 acceptance criteria

- A newly assigned customer receives expiry milestone alerts for the initial one-year date.
- A renewal moves reminders to the new date.
- No duplicate SIM_EXPIRY alerts are generated for the same cycle.
- Existing recharge-based expiry reminders continue to work.

### Implementation prompt

```text
Implement Phase 4 of docs/SIM_EXPIRY_DATE_IMPLEMENTATION_PLAN.md only. Align ExpiryDetectionScheduler with devices.sim_expiry_date, support initial validity without a recharge row, resolve stale cycles/alerts on renewal, fix the newer-recharge comparison, and add the scheduler tests listed in the plan. Stop after Phase 4 and report verification results.
```

---

## 11. Explicit non-goals

- No TCP/gateway/RabbitMQ protocol changes.
- No real telecom/SIM-provider API integration.
- No automatic device blocking, machine disabling, or service cutoff on expiry.
- No renewal UI in super-admin inventory unless separately approved; renewal is added only to the organization-admin Machines page.
- No removal of `lastSeenAt`; Machine Details can continue to use it.
- No temporary “calculate in the widget” logic. Expiry semantics stay in backend.

### Non-regression boundary

The implementation must preserve these behaviors byte-for-byte except where this plan explicitly says otherwise:

- Machine assignment/unassignment and `machine_assignments` history behavior.
- Machine status lifecycle (`IN_STOCK`, `ACTIVE`, etc.).
- ON/OFF command flow, command state machine, acknowledgement handling, audit tables, RabbitMQ contracts, and gateway behavior.
- Telemetry, voltage, battery, GSM, ignition, GPS/location, geofence, weather, schedules, and offline detection.
- Machine Details screen content, including its existing `Last connected` display.
- Super-admin machine inventory create/edit/delete behavior.
- Admin authentication, routing, navigation, token refresh, and global `apiClient` interceptors.
- Existing `/api/v1/recharges` response shape and any existing callers.

Allowed changes are limited to:

- One additive nullable database column on `devices`.
- Additional machine API response field `simExpiryDate`.
- One new machine-scoped renewal endpoint.
- One localized metadata substitution on the mobile Machine List card.
- One scoped renewal dialog/action on the organization-admin Machines page.
- Phase 4 scheduler alignment only.

---

## 12. Risks and edge cases

| Risk / edge case | Planned handling |
|---|---|
| Customer created long before machine assignment | Initial expiry still starts at first assignment, so an old customer can receive a full initial year on a newly assigned machine. |
| Multiple machines on one customer | Each device gets its own initial expiry based on that machine's first assignment date; dates may differ across machines. |
| Machine reassigned | Existing SIM expiry is retained; not reset under D5. |
| Recharge history has no `valid_until` | Initial expiry remains. |
| Multiple recharge rows | Maximum non-null `valid_until` can advance the effective expiry, but never below the initial complimentary validity. |
| Device replaced but machine remains | New device gets its own expiry; do not copy old SIM validity unless business says the plan transfers. |
| Leap-day first assignment | `LocalDate.plusYears(1)` / SQL equivalent gives `28/02` on a non-leap year. |
| Timezone boundary | Date-only storage plus the approved customer-facing timezone avoids display off-by-one. |
| Existing scheduler expects recharge rows | Phase 4 updates state sync without creating fake financial history. |
| Admin submits two renewals quickly | Device row is locked and the effective expiry is advanced transactionally, so the later expiry is not lost. |
| Admin enters an older/wrong date | Backend rejects expiry downgrades and past dates; no partial state is written. |
| Renewal amount is not yet collected | Amount is still required because the current `recharges` schema treats rows as actual recharge records; do not create misleading zero-amount rows without a separate product decision. |

---

## 13. Final acceptance example

Given:

- Customer `ABC Farm` already exists.
- Machine `YG000123` is first assigned to that customer on `08/12/2026`.
- The machine's device has no previous SIM expiry and no recharge.

Then:

- `devices.sim_expiry_date = 2027-12-08`.
- `GET /api/v1/machines` returns `"simExpiryDate": "2027-12-08"` for `YG000123`.
- The Machine List card shows `SIM Expire` and `08 Dec 2027` under the recommended D1 format.
- The Machine List card no longer shows `Last connected` in that metadata slot.

Renewal example:

- On `01/11/2027`, the customer buys the next year's plan.
- Admin clicks **Renew Plan** for `YG000123` and manually enters the purchased plan end date `08/12/2028`.
- Admin enters the actual amount and confirms.
- Backend creates one `recharges` row and updates `devices.sim_expiry_date` to `2028-12-08` in the same transaction.
- Admin portal shows `08 Dec 2028` for the machine.
- The mobile app subsequently receives `"simExpiryDate": "2028-12-08"` and displays the renewed date to the customer.

Reminder example:

- Before renewal, the scheduler tracks expiry `2027-12-08` and sends milestone reminders on `2027-12-01`, `2027-12-05`, `2027-12-07`, and `2027-12-08` according to the configured `7,3,1,0` milestones.
- After renewal, reminders for the old `2027-12-08` cycle are resolved/cancelled and the scheduler tracks the new `2028-12-08` cycle.
- No fake zero-amount recharge row is created for the initial complimentary year.

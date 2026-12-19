# QR-Based Fencing Machine Customer Registration — Implementation Plan

**Status:** Phases 1-6 implemented and deployed to production (backend, admin-web); mobile v1.1.7 APK/AAB built and signed — Play Console upload pending. Rollout items remaining: keep `security.force-password-change.enabled` OFF until the mobile release is published, resolve duplicate normalized customer mobiles, print QR stickers.
**Created:** 16 December 2026
**Scope:** Let a customer or seller register a customer against an already-registered machine by scanning a QR code (or typing the Machine ID) on a public web page. The registration becomes a request that an organization admin approves. On approval the customer is created (or reused) and the machine is assigned, using the existing services. A new customer starts with the default password `yantrago` and must set their own password on the first login in the mobile app.

This is a production feature. Follow `AGENTS.md` rule 20: implement one phase at a time, stop after each phase, and wait for user approval before starting the next phase.

---

## 1. What does not change

This feature is additive. The following existing flows keep their current behaviour, endpoints and screens:

| Existing flow | Where it lives today |
|---|---|
| Super-admin creates, edits and deletes machines | `MachineController` `POST/PUT/DELETE /api/v1/machines`, `admin-web/src/app/super-admin/machines/page.tsx` (deletion gains only the pending-request guard, section 5.5) |
| Super-admin assigns a machine to an organization | `POST /api/v1/machines/{id}/assign-org` |
| Admin creates, edits, deactivates and deletes customers | `CustomerController`, `CustomerService` |
| Admin assigns or unassigns a machine to a customer | `POST /api/v1/machines/{id}/assign-customer`, `/unassign-customer`, and the `assignedMachineId` field on customer create/update |
| Admin resets a customer password to the default | `POST /api/v1/customers/{id}/reset-password` |
| RBAC and tenant isolation | `SecurityConfig`, `TenantGuard` |
| Commands, telemetry, TCP gateway, RabbitMQ contracts | Not touched |

Two existing areas get an addition in Phases 5 and 6 only, for the first-login password setup (section 8): login returns one extra field, and the mobile app gets one new screen. Staff accounts and existing customers log in exactly as before.

Approval calls the existing `CustomerService.createCustomer` and `MachineService.assignMachineToCustomer` methods. It does not write `machines.customer_id` or `machine_assignments` itself.

Only organization admins approve (decision D1). The super-admin can view requests but not approve, reject or edit them.

Two small guards are added inside existing methods (they extend, not change, current behaviour):

1. `MachineService.deleteMachine` refuses to delete a machine that has a `PENDING` registration request, so a pending request can never vanish silently. Approved and rejected requests are removed with the machine, as the rest of the machine's history already is (section 5.5).
2. `CustomerService.deleteCustomer` deletes the customer's registration requests before the customer row is removed, inside the existing erasure flow, so the name and mobile number do not outlive the customer (section 5.6).

---

## 2. Current state (verified against the code)

### Machines

- `machines.machine_id` is the public Machine ID. It is auto-generated as `YG` plus six digits (`YG000001`), unique, and not editable. It is sequential, so it can be guessed and must not be treated as a secret.
- `machines.organization_id` is nullable. A new machine is created with no organization and status `IN_STOCK`; the super-admin assigns it to an organization later.
- The only statuses the code sets are `IN_STOCK` (not assigned to a customer) and `ACTIVE` (assigned to a customer). There is no `AVAILABLE`, `ASSIGNED`, `SUSPENDED`, `MAINTENANCE` or `DEACTIVATED` status, and this plan adds none.
- The IMEI is on `devices`, linked by `devices.machine_id`.

### Assignment

- There are two assignment paths: `MachineService.assignMachineToCustomer` (public, also creates the disabled "Theft Protection — Movement" rule) and a private method in `CustomerService` used by customer create/update (no movement rule).
- Both paths close any active `machine_assignments` row and create a new one. Assigning an already-assigned machine silently moves it to the new customer. Nothing in the database prevents two active assignments for one machine.
- `MachineService.assignMachineToCustomer` reads the organization from the tenant context (`OwnerContextService.getOrganizationId()`), which is set for organization users and is null for the super-admin, so the method throws when the super-admin calls it. The super-admin assigns machines today through the customer form (`assignedMachineId`), which uses the `CustomerService` path.
- A customer can hold more than one machine.

### Customers, login and passwords

- `CustomerService.createCustomer` creates a `users` row with `email = phone` (the login ID), role `customer`, and the default password `yantrago` stored as a BCrypt hash, then the `customers` row. This is already the behaviour for every admin-created customer.
- Customer phone uniqueness is checked per organization with an exact string match. Phone numbers are not normalized; stored values may contain `+91`, spaces or dashes.
- `CustomerService.updateCustomer` changes `customers.phone` but not the login ID (`users.email`), so the two can drift apart. The login ID cannot be changed anywhere today. A registration request therefore always keeps the number as submitted; if the admin later edits the customer's phone, the request list still shows the original submitted number.
- Login looks the user up with `UserRepository.findByEmail`, across all organizations. If the same phone number became a login ID in two organizations, the lookup would return two rows and neither account could log in.
- **There is no forgot-password flow and no change-password screen today.** `docs/FORGOT_PASSWORD_IMPLEMENTATION_PLAN.md` is a draft, `SmsService` is a stub, and the mobile app has no password screen. The only way to change a customer password is the admin reset, which sets it back to `yantrago`.
- The mobile login screen rejects a password shorter than 6 characters (`Validators.password`). The backend login only requires a non-blank password.

### Public access and rate limiting

- `SecurityConfig` permits only `/api/v1/auth/**`, health and actuator paths without a JWT. A new public path needs its own `permitAll` entry.
- `RateLimitFilter` is per IP, but the production stream proxy hides the client IP, so all clients share one bucket. Per-IP limiting cannot be relied on for the public endpoints.
- Nginx sends `/api/` to the backend and everything else on `https://yantrago.com` to the admin web (Next.js 14). A public page added to the admin web is reachable without an Nginx change. The admin web has no middleware; authentication is enforced inside the `(admin)` and `super-admin` layouts only.

### Other

- No QR library exists in the backend `pom.xml` or the admin web `package.json`.
- The latest migration is `V61`. `V58` is reserved (see `COMMAND_SCALING_IMPLEMENTATION_PLAN.md`). The forgot-password draft also names `V61`, which is now taken.

---

## 3. Corrections to the previous version of this document

| # | Previous text | Corrected |
|---|---|---|
| 1 | Machine ID example `YG-000123` | Real format is `YG000123`. |
| 2 | Lifecycle `AVAILABLE → REGISTRATION_REQUESTED → ASSIGNED → ACTIVE`, plus `SUSPENDED`, `MAINTENANCE`, `DEACTIVATED` | The application has `IN_STOCK` and `ACTIVE`. The machine stays `IN_STOCK` while a request is pending; only the request has a status. |
| 3 | "The customer can use the existing forgot-password/reset-password flow" | No such flow exists yet. See section 8. |
| 4 | "Database constraints prevent more than one active assignment" | No such constraint exists, and adding one would break the existing reassignment code (section 7.3). Duplicate assignment is prevented by a row lock at approval instead. |
| 5 | "Public registration endpoints are rate-limited" | Per-IP limits do not work in production today. The plan uses a shared bucket plus database caps (section 9). |
| 6 | Machine must "belong to, or be assignable to" an organization | The machine must already be assigned to an organization, otherwise there is no admin to approve the request. |
| 7 | Approval by "admin" in general | Only organization admins approve, and only requests of their own organization. The super-admin can view (decision D1). |
| 8 | Request statuses included `CANCELLED`; request had a `REQ-10025` number | Reject with a reason covers cancellation. The request is identified by its UUID, Machine ID and date. |
| 9 | No implementation phases | Added in section 11. |
| 10 | QR contains a secure token mapped to the machine | The QR link contains the Machine ID itself (decision D3). The Machine ID can be typed by hand anyway, so a token added no protection. The IMEI is still never in the QR. |

---

## 4. User journey

| Step | Who | Action | System behaviour |
|---|---|---|---|
| 1 | Super-admin | Opens the QR for a machine in the inventory page and prints the sticker. | The QR holds the link `https://yantrago.com/register-machine/YG000123`. The sticker shows the QR and the Machine ID in text. |
| 2a | Customer or seller | Scans the QR. | The registration page opens with the Machine ID from the link filled in and read-only. |
| 2b | Customer or seller | Opens `https://yantrago.com/register-machine` directly. | The page shows an editable Machine ID field. |
| 3 | Customer or seller | Enters customer name and mobile number, taps Register. | The backend validates and stores a `PENDING` request. No customer is created and no machine is assigned. |
| 4 | Customer or seller | Sees "Registration submitted successfully. Your machine will be activated after admin approval." | — |
| 5 | Organization admin | Opens Registration Requests in the admin web, reviews, optionally corrects the name or mobile number. | The nav item shows the number of pending requests. |
| 6 | Organization admin | Approves or rejects. | Approve: customer created or reused, machine assigned, request `APPROVED`. Reject: request `REJECTED` with a reason; nothing else changes. The rejected request is deleted automatically after 7 days. |
| 7 | Customer | Logs in to the mobile app with the mobile number and the default password `yantrago`. | The Set New Password screen opens instead of the machine list. |
| 8 | Customer | Enters New Password and Re-enter New Password, taps Submit. | The new password is saved and the machine list opens with the assigned machine. |

After a machine is assigned, both the QR and the manual Machine ID show "This machine is already registered." and no form.

---

## 5. Rules

### 5.1 Eligibility of a machine

A machine can be registered only when all of these hold:

1. It exists.
2. `organization_id` is set and that organization is active.
3. `customer_id` is null and `status = 'IN_STOCK'`.
4. It has no `PENDING` request.

Public responses use three outcomes only: eligible, "This machine is already registered" (rule 3 fails), and "A registration request for this machine is already waiting for approval" (rule 4 fails). Rules 1 and 2 return one generic message, "This machine cannot be registered. Please contact your seller.", so the page does not reveal which machines exist or which are unsold stock.

### 5.2 Input

- Customer name: required, trimmed, 2–255 characters.
- Mobile number: strip every non-digit, keep the last 10 digits, require exactly 10 digits starting with 6–9. The normalized 10-digit value is what is stored and what becomes the login ID. This is the same rule as section 4 of the forgot-password draft.
- Machine ID (from the link or typed): trimmed, upper-cased, must match `^YG\d{6}$`. The backend validates it the same way in both cases; a link is only a convenience and is not trusted more than typed input.
- The public request never carries an organization ID, customer ID, IMEI or password. The organization always comes from the machine.

### 5.3 Approval

Approval runs in one transaction:

1. Load the request; it must be `PENDING` and belong to the admin's organization (`TenantGuard`). The organization comes from the admin's JWT, never from the request body.
2. Lock the machine row (`SELECT ... FOR UPDATE`) and re-check section 5.1 rules 1–3. If the machine was assigned in the meantime, for example through the existing Machines page, approval fails with "Machine is already assigned" and the admin rejects the request.
3. Find an existing customer in the machine's organization whose normalized phone equals the request's number.
   - One match: reuse it. Its password and details are not changed.
   - No match: check that no `users` row in any organization uses this number as its login ID — whether that account is a customer, an admin, an operator or the super-admin. If one does, approval fails with a clear message, because login is looked up across organizations. Otherwise call `CustomerService.createCustomer` with the name and number.
   - More than one match: approval fails; the admin must fix the duplicate customers first.
4. Call `MachineService.assignMachineToCustomer(machineUuid, customerId)`.
5. Set the request to `APPROVED` with `reviewed_by`, `reviewed_at` and `customer_id`.
6. Write an audit log entry.

Reject sets `REJECTED`, `reviewed_by`, `reviewed_at` and an optional reason, and writes an audit log entry.

### 5.4 Cleanup of rejected requests

A scheduled job runs once a day and deletes `REJECTED` requests whose `reviewed_at` is more than 7 days old (decision D6). `PENDING` and `APPROVED` requests are not touched by the job. An approved request is removed only when its customer is deleted (section 5.6) or its machine is deleted (section 5.5).

### 5.5 Machine deletion

The super-admin can delete machines through the existing inventory page. Rules:

- Deleting a machine that has a `PENDING` registration request is refused with "Cannot delete: this machine has a pending registration request." The super-admin asks the organization admin to reject the request first.
- For any other machine, deletion works as today. Its registration requests are removed with it by the database cascade, the same way the machine's assignment and device history already are.

### 5.6 Customer deletion

When a customer is deleted through the existing customer flow, their registration requests (in any status) are deleted first, inside the same transaction and before the customer row is removed. The existing erasure order is kept: unassign machines, erase the user account, delete the requests, delete the customer.

### 5.7 Editing a pending request

When the admin corrects the customer name or mobile number:

- The same input rules as submission apply (section 5.2), including mobile normalization.
- The same pre-checks as approval run immediately — the cross-organization login-ID check and the duplicate-customer check — so a bad number is rejected while editing instead of failing later at approval.
- Only `PENDING` requests can be edited.

### 5.8 Requests with no end

A `PENDING` request never expires. If the customer never follows up, the machine stays blocked for re-registration until an admin rejects the request. To keep these visible, the admin list shows pending requests oldest first and marks any request older than 3 days, so the admin can contact the customer or reject it. The organization admin is the only one who can clean up junk requests; machines should therefore be assigned to their organization before stickers are handed out, so someone is actually watching the queue.

---

## 6. API contract

DTOs are records validated with `@Valid`. Errors use the `GlobalExceptionHandler` shape.

### Public (no JWT), under `/api/v1/public/machine-registrations`

| Method and path | Purpose | Response |
|---|---|---|
| `GET /{machineId}` | Check a Machine ID before showing the form. | `200 { "machineId": "YG000123", "status": "ELIGIBLE" \| "ALREADY_REGISTERED" \| "PENDING" }`; `404` with the generic message for an unknown or ineligible machine. |
| `POST /` | Submit a registration. Body: `machineId`, `customerName`, `mobileNumber`. | `201 { "message": "Registration submitted successfully. ..." }`; `409` for already registered or pending; `400` for validation; `404` generic. |

The response never includes the IMEI, the organization, or whether the mobile number already belongs to a customer.

### Admin (JWT), under `/api/v1/machine-registrations`

| Method and path | Roles | Purpose |
|---|---|---|
| `GET /?status=PENDING` (paginated) | `ADMIN`, `ORG_ADMIN`, `SUPER_ADMIN` | List requests. Organization users see their organization only; the super-admin sees all. Pending requests are sorted oldest first (section 5.8). Includes Machine ID, machine name, IMEI, customer name, mobile number, organization name (super-admin), dates, status, and the matched existing customer if any. |
| `GET /pending-count` | same | Number for the nav badge. |
| `PUT /{id}` | `ADMIN`, `ORG_ADMIN` | Correct name or mobile number while `PENDING`, with the validation in section 5.7. |
| `POST /{id}/approve` | `ADMIN`, `ORG_ADMIN` | Section 5.3. |
| `POST /{id}/reject` | `ADMIN`, `ORG_ADMIN` | Body: optional `reason`. |

`ADMIN` and `ORG_ADMIN` are the two organization-admin roles that the existing `assign-customer` endpoint already allows. The super-admin gets `403` on edit, approve and reject.

### QR link

The QR encodes `https://yantrago.com/register-machine/YG000123` (decision D5). The admin web builds it from its own origin and the Machine ID it already has, so the QR needs no backend endpoint and no stored data. A damaged sticker is simply printed again; the link for a machine never changes.

---

## 7. Database

One migration, `database/migrations/V62__machine_registration.sql` (use the next free number if another feature ships first; `V58` stays reserved).

### 7.1 No token table

The QR link carries the Machine ID (decision D3), so nothing is stored for the QR.

### 7.2 `machine_registration_requests`

| Column | Type | Notes |
|---|---|---|
| `id` | `UUID` PK | |
| `organization_id` | `UUID NOT NULL` FK `organizations(id) ON DELETE CASCADE` | Copied from the machine at submission. |
| `machine_id` | `UUID NOT NULL` FK `machines(id) ON DELETE CASCADE` | |
| `customer_name` | `VARCHAR(255) NOT NULL` | |
| `mobile_number` | `VARCHAR(10) NOT NULL` | Normalized. |
| `status` | `VARCHAR(20) NOT NULL` | `PENDING`, `APPROVED`, `REJECTED`. |
| `customer_id` | `UUID` FK `customers(id) ON DELETE CASCADE` | Set on approval. The cascade is a backstop only; the requests are deleted explicitly inside the existing customer-erasure flow (section 5.6). |
| `reviewed_by` | `UUID` | Admin user ID. |
| `reviewed_at` | `TIMESTAMPTZ` | |
| `rejection_reason` | `VARCHAR(500)` | |
| `created_at`, `updated_at` | `TIMESTAMPTZ NOT NULL` | |

Indexes: `(organization_id, status, created_at DESC)` for the admin list, and a partial unique index on `(machine_id) WHERE status = 'PENDING'` so two simultaneous submissions cannot both create a pending request.

There is no "QR or manual" column: with the Machine ID in the link, the server cannot tell a scanned link from a typed one.

### 7.3 Not added: unique active assignment

Do not add a unique index on `machine_assignments (machine_id) WHERE unassigned_at IS NULL`. The existing reassignment code closes the old row and inserts the new one in the same flush, and Hibernate executes inserts before updates, so the index would make existing reassignments fail. The row lock in section 5.3 is what stops two approvals from both succeeding.

### 7.4 `users.must_change_password` (Phase 5)

A separate migration in Phase 5, `V63__users_must_change_password.sql` (or the next free number):

```sql
ALTER TABLE users ADD COLUMN IF NOT EXISTS must_change_password BOOLEAN NOT NULL DEFAULT FALSE;
```

Every existing user gets `FALSE`, so nobody who has an account today is affected. This is the only change to an existing table.

---

## 8. Initial password and first-login password setup

### 8.1 Initial password

- A customer created by approval gets the same default password as every admin-created customer today: `yantrago`, BCrypt-hashed by `CustomerService.createCustomer`. The public page collects no password and no OTP.
- An existing customer who is reused keeps their current password.
- The password is never stored on the request and never logged.

### 8.2 First login in the mobile app

1. The customer logs in with the mobile number and `yantrago`.
2. Because the account is marked `must_change_password`, the app opens the **Set New Password** screen instead of the machine list. The screen cannot be skipped or closed; the only other action is Logout.
3. The screen has two fields, **New Password** and **Re-enter New Password**, each with a show/hide button, and a **Submit** button.
4. On Submit the backend saves the new password, clears the mark, and the app opens the machine list.
5. From then on the customer logs in with the new password and never sees the screen again.

### 8.3 Password rules

The users are farmers, so the password is deliberately easy. There are no complexity rules: no required capital letter, digit or symbol, and a simple word or number is accepted.

Only these checks apply:

| Check | Reason |
|---|---|
| Both fields must be the same. | Protects against a typing mistake that would lock the customer out. |
| At least 6 characters. | The existing login screen already refuses a password shorter than 6 characters, so a shorter one could be set but never used to log in. See decision D7. |
| At most 72 characters. | Technical limit of BCrypt. No farmer will reach it. |

`yantrago` itself can be chosen again (decision D8).

### 8.4 When the mark is set

| Event | `must_change_password` |
|---|---|
| Customer created by QR approval | `TRUE` |
| Customer created by an admin in the admin web | `TRUE` (same `createCustomer` code; decision D9) |
| Admin uses Reset Password on a customer | `TRUE`; the password is `yantrago` again and the screen appears at the next login |
| Customer sets a new password | `FALSE` |
| Existing customers at rollout | `FALSE`, not asked to change (decision D10) |
| Admin, operator and super-admin accounts | Always `FALSE` |

### 8.5 Backend enforcement

The screen alone is not protection, because an old app version or a direct API call would skip it. The backend enforces it:

- The login response's `user` object gets a new field `mustChangePassword`. The access token carries the same information as a claim; the refresh endpoint re-reads it from the database.
- While the mark is set, every request with that token is refused with `403` and code `PASSWORD_CHANGE_REQUIRED`, except `/api/v1/auth/**`. WebSocket connections are refused too.
- New endpoint `POST /api/v1/auth/me/password`, authenticated, body `{ "newPassword": "...", "confirmPassword": "..." }`. It is accepted only while the mark is set, so it cannot be used as a general change-password without the old password. It stores the BCrypt hash, clears the mark, revokes the user's other sessions with `SessionRevocationService`, and returns a fresh token pair so the app continues without a second login.
- The whole behaviour sits behind a configuration switch, `security.force-password-change.enabled`, default off. With the switch off, the mark is never set and nothing is enforced. It is turned on only after the mobile app version with the new screen has been released, so customers on an old app version are not locked out.

### 8.6 Remaining risk

Between approval and the customer's first login, the account is still on `yantrago`. Someone who knows the mobile number could log in first and set their own password. The real customer would then be unable to log in until the admin uses Reset Password. This window is far smaller than today's situation, where the default password stays forever. Closing it completely needs OTP, which is out of scope here.

If a customer forgets the new password, the admin uses the existing Reset Password action; the customer logs in with `yantrago` and sets a new one again. A self-service forgot-password flow remains a separate plan.

---

## 9. Security requirements

- The public endpoints get a `permitAll` entry in `SecurityConfig` for `/api/v1/public/machine-registrations/**` only.
- Rate limiting: add dedicated buckets in `RateLimitFilter` for the public registration path — one for submissions (for example 30 per minute in total, since the client IP is not available) and one for lookups (for example 60 per minute), because the lookup reveals whether a Machine ID exists and Machine IDs are sequential. Database caps do the real work on submissions: one `PENDING` request per machine, and at most 5 `PENDING` requests per mobile number.
- Because Machine IDs are sequential, someone can file junk requests against unsold machines and block the real customer until an admin rejects them. The caps above limit the damage; the admin list must make rejecting quick.
- Tenant isolation: organization users see and act on their organization's requests only; the organization is taken from the JWT and compared to the request row. The super-admin can only read requests across organizations.
- Approve, reject and edit are written to the audit log with the acting user. Public submissions are logged with the Machine ID and request ID; the mobile number is masked in logs.
- The public page and API do not show the IMEI.
- All SQL is parameterized.

---

## 10. Admin web

- **Public page** `admin-web/src/app/(public)/register-machine/[[...machineId]]/page.tsx`: outside the authenticated layouts, mobile-first, no login. With a Machine ID in the link it calls the check and shows the Machine ID read-only; without one it shows the Machine ID input. It handles loading, error, already-registered, pending and success states.
- **QR on the super-admin Machines page**: a "QR" action per row opens a dialog with the QR, the Machine ID in text, and Print. The QR is drawn in the browser with the `qrcode` npm package (pin a version at least 7 days old). No paid service and no backend call. Print stickers only after the machine has been assigned to its organization; before that the scan fails with the generic message, because no admin exists to approve.
- **Registration Requests pages**: `admin-web/src/app/(admin)/registration-requests/page.tsx` for organization admins and `admin-web/src/app/super-admin/registration-requests/page.tsx` for the super-admin, both built from one shared table component. The organization-admin page has the status filter, edit, approve and reject (with reason) actions, and a nav item with the pending count. The super-admin page is read-only: the same table with the organization column and no action buttons.
- No push, SMS or email is sent to admins; the pending count is the notification.

---

## 10a. Mobile app

One addition, in Phase 6:

- `mobile/lib/features/auth/pages/set_password_page.dart`, a `ConsumerStatefulWidget` with the two fields, Submit and Logout. It calls the API through the auth provider, never directly.
- The user model and auth state carry `mustChangePassword`.
- Route `/set-password` in `app_router.dart`. The redirect sends a logged-in user with `mustChangePassword` to this route from every other location, and sends everyone else away from it.
- Strings in `app_en.arb`, `app_hi.arb` and `app_mr.arb`, with user-friendly error messages for "passwords do not match" and "too short".
- A loading state on Submit and a retry on network failure.

No other mobile screen changes.

---

## 11. Implementation phases

Each phase is deployable and testable on its own. Stop after each phase for verification.

### Phase 1 — Schema and public registration API (backend)

- `V62__machine_registration.sql` (section 7.2).
- Entity `MachineRegistrationRequest` (extends `BaseEntity`) and repository.
- `MachineRegistrationService`: eligibility (section 5.1), input normalization (section 5.2), submission.
- `PublicMachineRegistrationController`, `SecurityConfig` entry, rate-limit bucket, caps.
- New exceptions mapped in `GlobalExceptionHandler` to `404`, `409`.
- Unit tests: eligibility outcomes, Machine ID and phone normalization, duplicate pending, caps, and a security test that the public path needs no JWT while every other path still does.

Result: a request can be created with an HTTP client and seen in the database. Nothing is assigned.

### Phase 2 — Admin review API (backend)

- List, pending count, edit, approve, reject endpoints (section 6).
- Approval transaction (section 5.3), including the locking `MachineRepository` query, the normalized-phone customer lookup, and the cross-organization login-ID check.
- Daily cleanup job for rejected requests (section 5.4).
- The two guards in existing methods: `MachineService.deleteMachine` refuses deletion with a pending request (section 5.5), and `CustomerService.deleteCustomer` deletes the customer's requests inside the erasure flow (section 5.6).
- Audit log entries.
- Unit tests: approve with new customer, approve with existing customer, super-admin refused on approve/reject/edit, machine assigned meanwhile, duplicate customers, login ID used by any user in another organization, organization admin acting on another organization's request, approve twice, reject, edit validation (section 5.7), cleanup deletes only rejected requests older than 7 days, machine deletion refused with a pending request and allowed otherwise, customer deletion removes the approved request.

Result: the full flow works through the API. Run the existing `CustomerServiceTest` and machine tests to confirm the existing customer and machine endpoints behave as before.

### Phase 3 — QR and public registration page (admin web)

- `qrcode` dependency, QR dialog on the super-admin Machines page, print layout.
- Public registration page.
- `npm run lint`, `npm run type-check`, `npm run build`.

Result: a printed QR opens the page on a phone and creates a request.

### Phase 4 — Registration Requests pages (admin web)

- Shared requests table, the organization-admin page with approve/reject/edit dialogs and the pending-count nav item, and the read-only super-admin page.
- Lint, type-check, build.

Result: an organization admin can complete onboarding without using an HTTP client.

### Phase 5 — First-login password setup (backend)

- `V63__users_must_change_password.sql` and the `User` field (section 7.4).
- Configuration switch `security.force-password-change.enabled`, default off.
- `CustomerService.createCustomer` and `resetCustomerPassword` set the mark when the switch is on.
- `mustChangePassword` in the login response and access-token claim; refresh re-reads it.
- Enforcement filter after `JwtAuthFilter`, and the WebSocket check (section 8.5).
- `POST /api/v1/auth/me/password` with the checks in section 8.3.
- Unit tests: mark set on create and reset; blocked request returns `PASSWORD_CHANGE_REQUIRED`; auth paths stay open; mismatch, too short, success; mark cleared; endpoint refused when the mark is not set; staff and existing users unaffected; everything unchanged with the switch off.

Result: deployable with the switch off and no visible change. With the switch on in staging, the behaviour can be verified with an HTTP client.

### Phase 6 — Set New Password screen (mobile)

- Section 10a.
- Widget test for the screen, unit tests for the model field and the router redirect, golden baseline if the screen gets one.
- `dart format` on changed files, `flutter analyze`, `flutter test`, `flutter gen-l10n` (AGENTS.md section 25).

Result: a new customer on the new app version is taken through password setup. The production switch stays off until this version is published.

### Phase 7 — QA and rollout

- Rollout order: publish the mobile app from Phase 6 first, then turn on `security.force-password-change.enabled`, then start handing out QR stickers.
- First login: default password leads to the setup screen; mismatch and short password are refused; after Submit the machine list opens; next login needs the new password; admin reset brings the screen back; an existing customer and an admin never see the screen.
- End-to-end on staging: QR path, manual path, already registered, pending, reject then re-register, existing customer with a second machine, machine without an organization, super-admin can view but not approve, two admins approving at once, rejected request gone after 7 days, deleting a machine with a pending request refused, deleting a machine without one removes its requests, deleting a customer removes their requests.
- Regression of the unchanged flows in section 1.
- Data check before rollout: customers whose phone does not normalize to 10 digits, and numbers used by more than one customer or user. These cannot be matched automatically.
- Confirm the public page and API through production Nginx.
- Print and scan a real sticker.

---

## 12. Acceptance criteria

- Scanning a valid QR shows the correct Machine ID, read-only.
- Opening the URL without a Machine ID allows manual Machine ID entry.
- Submitting creates exactly one `PENDING` request and changes nothing on the machine or customers.
- An assigned machine shows "This machine is already registered" by QR and by manual entry.
- A machine with a pending request cannot receive a second request.
- An organization admin sees and approves only their organization's requests; the super-admin sees all requests but cannot approve, reject or edit any.
- A rejected request is deleted 7 days after rejection; pending and approved requests are not.
- A machine with a pending request cannot be deleted; deleting any other machine removes its requests.
- Deleting a customer removes their registration requests.
- Approval creates or reuses the customer, assigns the machine through the existing service, sets the machine `ACTIVE`, and the customer sees the machine in the mobile app after login.
- A new customer who logs in with `yantrago` sees the Set New Password screen and cannot reach any other screen or API until a password is set.
- Any password of 6 or more characters is accepted when both fields match; no capital letter, digit or symbol is required.
- After setting the password the customer is not asked again, and the old password `yantrago` no longer works unless the customer chose it.
- Existing customers and all staff accounts log in as before and never see the screen.
- Two concurrent approvals for the same machine cannot both succeed.
- Rejection changes no customer or machine data.
- Every flow in section 1 behaves exactly as before.

---

## 13. Decisions (confirmed 16 December 2026)

| # | Decision | Confirmed answer |
|---|---|---|
| D1 | Can the super-admin approve requests? | No. Only organization admins (`ADMIN`, `ORG_ADMIN`) approve, reject and edit. The super-admin has a read-only view. No existing method is changed. |
| D2 | What happens when someone registers a machine that has no organization yet? | Rejected with the generic message. The super-admin must assign the organization first, as today. (Plan default; not separately confirmed.) |
| D3 | Opaque QR token, or Machine ID directly in the QR link? | Machine ID directly in the link. No token table and no token endpoints. |
| D4 | Password hardening | Default password `yantrago` plus a forced Set New Password screen on first login, with no complexity rules (section 8). |
| D5 | Public URL | `https://yantrago.com/register-machine/YG000123` for the QR and `https://yantrago.com/register-machine` for manual entry. Stickers are printed with this URL, so it cannot change later without reprinting. |
| D6 | Personal data on requests | Rejected requests are deleted 7 days after rejection. An approved request is deleted when its customer is deleted. |
| D7 | Minimum password length | 6 characters, matching the existing login screen. |
| D8 | Can the customer choose `yantrago` again as the new password? | Yes, allowed. Such an account stays on the password everyone knows; this is accepted. |
| D9 | Do admin-created customers also get the setup screen? | Yes. |
| D10 | Are existing customers asked to set a new password? | No. They continue as today. |

---

## 14. Out of scope

- OTP and password fields on the public page.
- Automatic assignment without admin approval.
- Ownership transfer between customers.
- SMS, push or email notifications for requests.
- Self-service forgot password, and a general change-password screen for customers who already set one.
- Password complexity rules.
- Any change to the flows in section 1, the TCP gateway, commands, telemetry or RabbitMQ contracts.

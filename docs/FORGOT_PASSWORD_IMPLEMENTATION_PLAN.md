# Forgot Password (SMS OTP) — Implementation Plan

**Status:** Backend phases 1-3 implemented, disabled by default. Mobile phases 4-5 implemented: the full recovery flow (entry, OTP verification, new password, success) is available in all builds. Live SMS delivery verification and production rollout remain pending in Phase 6.
**Created:** 14 December 2026  
**Source:** `YantraGO_Forgot_Password_Implementation_Plan.docx`, revised against the YantraGO codebase  
**Updated:** 24 December 2026

**Scope:** Let a mobile-app customer reset a forgotten password using a **6-digit OTP** sent to the registered mobile number. Send a separate security notification after the reset commits.

This is a production feature. Follow `AGENTS.md` rule 20: implement one phase at a time, stop after each phase, and wait for user approval before starting the next phase.

---

## 1. Changes from the original document

| # | Original document | Revised for this codebase |
|---|---|---|
| 1 | Six-digit OTP | Keep six digits (`000000`–`999999`, leading zeros kept) and a five-minute lifetime to match the supplied SMS. |
| 2 | MSSQL (`BIGINT IDENTITY`, `UNIQUEIDENTIFIER`, `DATETIME2`, `BIT`) | PostgreSQL 15 with a Flyway migration in `database/migrations/`. UUID primary key, `TIMESTAMPTZ`, `BOOLEAN`, snake_case names. |
| 3 | Routes under `/api/auth/...` | Routes under `/api/v1/auth/forgot-password/...`. |
| 4 | Responses wrapped in `{ "success": true, ... }` | No `success` envelope. Success returns a plain DTO; errors use the `GlobalExceptionHandler` shape `{ timestamp, status, error, message }` plus a `code` field. |
| 5 | "Argon2id or bcrypt" | BCrypt only, through the existing `PasswordEncoder` bean. Do not introduce Argon2id; existing hashes are BCrypt. |
| 6 | "Send the OTP using the configured SMS gateway" | Replace mock delivery with a backend-only 3Bits Technologies adapter behind `SmsService` (section 2.1). |
| 7 | "Look up the account using the registered mobile number" | Phone numbers are not unique or normalized in the database. Lookup rules are defined in section 4. |
| 8 | `send-otp` response has no `challengeId`, but `verify-otp` needs one | `send-otp` always returns a `challengeId`, for unknown numbers too, so the response does not reveal whether the account exists. |
| 9 | "Rate limit by account, IP and device" | Durable phone limits plus a shared SMS budget. Use IP limits only when real client IPs are available (section 6). |
| 10 | "Revoke existing sessions according to the session architecture" | Use `SessionRevocationService.revokeForPasswordReset` in the reset transaction, then close sockets after commit. |
| 11 | Password policy unspecified | Proposed recovery policy: nonblank, at least 8 characters and at most 72 UTF-8 bytes for BCrypt. Reject the default and current password. Do not change login or first-login validation. |
| 12 | Flutter state handling described generically | Riverpod provider, go_router routes, localized strings in `en`/`hi`/`mr`, golden baseline update — see section 8. |
| 13 | Timeline assumes the SMS gateway can be reused | That assumption is false (row 6). The team should re-estimate; the original table is not carried over. |

---

## 2. Current state

### Backend

- `AuthController` already exposes `/me/password` for authenticated mandatory password change. `ForcedPasswordChangeService` clears `mustChangePassword` and issues tokens. Recovery is separate and must not sign the customer in.
- `SecurityConfig` permits `/api/v1/auth/**` after the authenticated logout-all matcher. Document approval for these four pre-login POSTs as an exception to the project JWT rule. Do not broaden anonymous access. Verify the exact routes through the full security filter chain.
- `RateLimitFilter` uses in-memory Bucket4j (login 10/min, refresh 20/min, general 2,000/min). Its production notes say the stream proxy can hide client IPs. Treat the general limit as a shared ceiling, not per-customer protection.
- `SessionRevocationService.revokeAllSessions(userId)` — revokes all refresh tokens and closes the user's WebSocket sessions. Access tokens stay valid until they expire (15 minutes).
- `SmsService` exposes only the two approved recovery templates. The provider defaults to `none`; the dev profile also pins it to `none`.
- `NotificationService` — the `SMS` channel is hard-disabled, and the pipeline persists the message body in `notifications`. OTP messages must not go through it.
- `AuditLogInterceptor` — audits mutating requests whose path starts with one of `SENSITIVE_PATHS` (`/auth/login`, `/auth/logout`, `/auth/refresh`, ...).
- `UserErasureService` — deletes a user's rows table by table.
- `@EnableScheduling` is on; `@EnableAsync` is not.

### Users and phone numbers

- `users` has `email` (the login ID), `phone VARCHAR(50)` and `password_hash`. Uniqueness is `(organization_id, email)`; `phone` has no unique constraint and no index.
- `CustomerService.createCustomer` creates the customer's user with `email = phone` and `phone = phone`, default password `yantrago`. `CreateCustomerRequest.phone` is only `@NotBlank @Size(max = 50)`, so stored values may contain `+91`, spaces or dashes.
- Customer phone uniqueness is enforced per organization only. The same number can exist in two organizations.
- `CustomerService.updateCustomer` updates `customers.phone` but not `users.phone` or `users.email`, so the two can drift.
- `CustomerService.resetCustomerPassword` (admin action) resets to the default password and revokes sessions. It stays as is.

### Mobile

- `mobile/lib/features/auth/pages/login_page.dart` — one "Email or Mobile Number" field plus password. No forgot-password link.
- `mobile/lib/routing/app_router.dart` — the mandatory update gate takes precedence, then startup, mandatory `/set-password`, and ordinary login routing. Recovery must preserve this order.
- `mobile/lib/core/network/interceptors/auth_interceptor.dart` — skips the `Authorization` header only for `/auth/login`, and tries a token refresh on any `401`.
- `Validators.password` requires 6 characters (login form); the backend requires 8 on user creation.
- `mobile/test/features/login_screen_golden_test.dart` has a golden baseline of the login screen.

### Admin web

- No forgot-password flow. Out of scope for this plan.

---

## 2.1. 3Bits Technologies SMS contract

Flutter calls YantraGO only. The backend generates and verifies the OTP; 3Bits transports the text only. Expose two internal operations, `sendPasswordResetOtp` and `sendPasswordChangedNotice`, not a public arbitrary-text SMS endpoint. Keep both out of the persisted notification pipeline.

### Configuration and transport

Spring configuration uses validated `@ConfigurationProperties`. `sms.provider` selects transport, not public rollout. Keep `PASSWORD_RESET_ENABLED=false` until the complete backend and staging checks pass. Enabling recovery requires `PASSWORD_RESET_HMAC_SECRET` (generate a dedicated high-entropy secret of at least 32 characters). Phase 1 exposes no HTTP endpoints.

```yaml
sms:
  provider: ${SMS_PROVIDER:none}
  threebits:
    username: ${SMS_USERNAME:}
    password: ${SMS_PASSWORD:}
    timeout-seconds: ${SMS_TIMEOUT_SECONDS:15}
```

- The project owner confirmed 3Bits is HTTP-only. The adapter fixes the destination to `http://sms1.3bitstechnologies.com/api/sendmsg.php` and rejects redirects. Flutter must still use HTTPS to YantraGO.
- **Unresolved production risk:** HTTP exposes credentials, phone numbers and reset codes to interception and modification in transit. Log redaction cannot protect this connection. Recommend a provider-supported encrypted private connection or a TLS-capable gateway before live use. Document the remaining risk in the release review.
- Rotate the disclosed password before testing. Inject credentials and a separate OTP HMAC secret from deployment secrets. Never put them in Git, Flutter, test fixtures or example URLs. Reject incomplete configuration when enabled.
- The supplied contract is `GET` with query parameters `user` = username, `pass` = password, `sender` = `ELSTAR`, `phone` = registered 10-digit Indian number without `+91`, `text` = rendered template, `priority` = `ndnd`, `type` = `normal`. Use a URI builder to UTF-8 percent-encode each raw value once (spaces as `%20`). Never concatenate or pre-encode the template.
- Suppress query strings in HTTP client, proxy, tracing and exception logs. Set a 15-second total call deadline and disable automatic retries. Balance API integration and delivery reports are out of scope; the application's own send limits still apply.

### Exact SMS templates

The owner confirmed both `ELSTAR` templates work with exactly the seven parameters above. Do not send DLT entity IDs, template IDs or any additional fields.

Substitute only `{otp}` with the six ASCII digits, including leading zeros. Preserve spaces, case, punctuation, brand and URL. Do not translate SMS text with the Flutter locale.

```text
{otp} is your OTP to reset your password. It is valid for 5 minutes. Do not share this OTP with anyone. - Elecstark Technology https://elecstark.com
```

```text
Your password was changed successfully. If you did not do this, contact support immediately. - Elecstark Technology
```

### Dispatch and failure handling

1. Issue the challenge transactionally. After commit, use a bounded backend executor. Keep the plaintext OTP only in memory, never in a durable queue. Before dispatch, skip expired, replaced or consumed challenges and recheck the recipient. Never send for a decoy.
2. Default handling without a documented response format: record 2xx as `http_success` with provider acceptance `unknown`, non-2xx as `http_error`, and timeouts/network failures as `unknown`. Do not infer acceptance or delivery from HTTP status or guess body keywords. Only map `accepted` or `rejected` if a documented provider response becomes available. Log only outcome, purpose, internal correlation ID and latency, never raw responses.
3. On rejection, queue saturation, process interruption or uncertain delivery, do not replay the OTP automatically. Allow a fresh challenge after cooldown; keep the same public response for eligible and ineligible numbers. A timeout may still result in delivery. Alert on sustained failures.
4. Only after a successful password-reset commit, dispatch the second template to the same verified number. Never send it on verification alone, rollback or token replay. A failed notice must not undo the reset or cause the app to resubmit it. Monitor notice failures separately. In-memory dispatch is best effort; if guaranteed retry is required, use a transactional outbox for notices only, with a unique reset ID and provider-supported deduplication.

---

## 3. User journey

| Step | User action | System behaviour |
|---|---|---|
| 1. Request OTP | Tap "Forgot Password?", enter the registered mobile number, tap Send OTP. | Backend creates a 5-minute challenge and queues a 6-digit SMS OTP for eligible accounts. |
| 2. Verify OTP | Enter the 6-digit OTP, tap Proceed. | Backend validates the OTP and returns a short-lived, single-use reset token. |
| 3. Reset password | Enter New Password and Confirm Password, submit. | Backend saves the BCrypt hash, consumes the token, revokes refresh sessions and triggers the confirmation SMS after commit. |
| 4. Done | See "Password Reset Successful", tap Back to Login. | App returns to Login. The user is not signed in automatically. |

---

## 4. Account lookup rules

1. Accept exactly 10 ASCII digits starting with 6–9, optionally prefixed by `+91`. Remove that prefix only. Never truncate arbitrary input to the last 10 digits.
2. Match users whose normalized `users.phone` equals the input. `users.phone` is the number the OTP is sent to.
3. Require exactly the `customer` role (no additional privileged roles), an active, unlocked user, an active organization and one active `customers` row linked by both `user_id` and `organization_id`. A reset never unlocks or reactivates an account.
4. If no user matches, or more than one matches (same number in two organizations), send no SMS. The API response is identical in all cases.
5. The account to update is always taken from the challenge row on the server. The client never sends a `userId` or `organizationId`. Require matching normalized customer and user phone records in the same organization. Treat malformed or stale records as ineligible. Recheck eligibility and the challenge phone HMAC before verification and reset; never redirect a pending recovery to a changed number.

Add an expression index for candidate lookup only. Validate the full stored number after removing formatting spaces and dashes; a matching suffix alone is insufficient.

```sql
CREATE INDEX IF NOT EXISTS idx_users_phone_normalized
    ON users (right(regexp_replace(phone, '[^0-9]', '', 'g'), 10))
    WHERE phone IS NOT NULL;
```

`AuthService.login` uses `findByEmail` with the exact trimmed identifier, not a normalized phone lookup. Require a unique, usable `users.email` login ID that normalizes to the same phone. After reset, tell customers to use their **usual login ID**, not necessarily the 10 digits entered for recovery. Do not silently rewrite login IDs. Test a formatted login ID end to end.

Before rollout, report aggregate counts of duplicate numbers, ambiguous login IDs, malformed phones, mismatched records and excluded roles. Resolve discrepancies through support before enabling affected customers. Do not reuse the registration helper's last-10-digits truncation. Restrict cross-organization lookup to resolving an unambiguous candidate; all subsequent reads and writes use the resolved user and organization together.

---

## 5. API contract

All four endpoints are public, `POST`, JSON, under `/api/v1/auth/forgot-password`. Request DTOs are records validated with `@Valid`.

### 5.1 `POST /send-otp`

Request:

```json
{ "mobileNumber": "9876543210" }
```

Response `200` (identical for known and unknown numbers):

```json
{
  "challengeId": "5d0c1a0e-6f0b-4c53-9a3b-2f6c1b9f4d11",
  "expiresIn": 300,
  "resendAfter": 60,
  "message": "If this number is eligible, you should receive a code shortly."
}
```

### 5.2 `POST /verify-otp`

Request (`otp` validated with `^[0-9]{6}$`): OTPs, reset tokens and passwords must be JSON strings. Numeric coercion is not supported.

```json
{ "challengeId": "5d0c1a0e-6f0b-4c53-9a3b-2f6c1b9f4d11", "otp": "004821" }
```

Response `200`:

```json
{ "resetToken": "<opaque token>", "expiresIn": 300 }
```

### 5.3 `POST /reset-password`

Request:

```json
{ "resetToken": "<opaque token>", "newPassword": "<new password>" }
```

Response `200`:

```json
{ "message": "Password updated successfully." }
```

### 5.4 `POST /resend-otp`

Request:

```json
{ "challengeId": "5d0c1a0e-6f0b-4c53-9a3b-2f6c1b9f4d11" }
```

Response `200`: same shape as `send-otp`, with a **new** `challengeId`. Under the phone lock, accept only the latest unverified, unconsumed challenge within its five-minute lifetime. Reuse the stored phone HMAC for limits, including decoys; never accept a replacement recipient. For expired, locked or stale IDs, restart at `send-otp` subject to the same limits. Never promote a decoy to a real account on resend.

### 5.5 Errors

Errors use the standard body with a machine-readable `code`, following the `CommandInProgressException` precedent, so the app can localize them.

| HTTP | `code` | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Malformed mobile number, challenge ID, OTP, token or password. |
| 400 | `PASSWORD_NOT_ALLOWED` | Valid reset token but default or current password chosen. Allow correction until token expiry. |
| 400 | `OTP_INVALID` | Wrong OTP, or unknown `challengeId`. |
| 400 | `OTP_EXPIRED` | Challenge older than 5 minutes, already used, or replaced by a resend. |
| 400 | `OTP_LOCKED` | Third wrong attempt on the challenge. The user must request a new OTP. |
| 400 | `RESET_TOKEN_INVALID` | Reset token unknown, expired or already used. |
| 429 | `OTP_RATE_LIMITED` | Resend cooldown or send limit hit. Include `Retry-After`. |
| 503 | `SMS_UNAVAILABLE` | SMS transport disabled, system-wide SMS outage or send budget checks unavailable. Check before account lookup for send/resend only. Never expose individual provider failures. |
| 503 | `RECOVERY_DISABLED` | Recovery switch off; applies to all four endpoints. |
| 503 | `RECOVERY_UNAVAILABLE` | Shared verification/reset rate checks unavailable. Do not retry a mutation automatically. |

Return `Cache-Control: no-store` throughout. Map recovery validation errors without echoing rejected values. Domain failures never use `401`. The Flutter interceptor must also bypass refresh/replay on unexpected transport `401`s. When the feature switch is off, return a uniform `503 RECOVERY_DISABLED` for all four routes, without side effects. Invalidate outstanding challenges on emergency shutdown before re-enabling.

---

## 6. Security requirements

Keep the existing strict limits even with the larger six-digit code space.

| Control | Required behaviour |
|---|---|
| OTP generation | `SecureRandom`, 6 digits, zero-padded ASCII string. |
| OTP lifetime | 5 minutes, checked on the server. |
| Wrong attempts | Maximum **3** per challenge; the third failure invalidates it. The counter is incremented with a conditional `UPDATE` so parallel guesses cannot exceed the limit. |
| Resend cooldown | 60 seconds per phone number. |
| Send limit | Maximum 3 challenges per phone number per hour and 5 per 24 hours (`send-otp` and `resend-otp` combined, including decoys). Serialize limit checks and issuance per phone HMAC across backend instances. |
| Traffic and spend limits | Require configured shared send/resend and verify/reset ceilings plus a daily SMS budget before enabling recovery. Use atomic shared counters (Redis 7) across replicas. Apply admission limits before lookup to real and decoy requests alike; fail closed for new sends if unavailable. Size limits from staging traffic and provider quota. Only after confirming distinct client IPs through `TrustedProxyResolver`, add per-IP buckets of 5/min for send/resend and 10/min for verify/reset. Never use these small limits on a shared proxy address. |
| One active challenge | Issuing a new OTP invalidates any earlier open challenge for that phone number. |
| OTP storage | HMAC-SHA256 of `challengeId + otp` with a dedicated server secret. Compare in constant time. Never persist or log the plaintext OTP. A decoy must never yield a reset token. |
| Reset token | 32 random bytes, Base64URL. Opaque, not a JWT, so `JwtAuthFilter` cannot accept it. Stored as SHA-256 (`JwtService.hashToken`). Valid 5 minutes, single use. |
| Password storage | BCrypt via the `PasswordEncoder` bean. Validate without trimming: nonblank, minimum 8 Unicode code points, maximum 72 UTF-8 bytes. Reject the customer default and a match against the current hash. Enforce on the server; mirror length checks in Flutter. |
| Enumeration resistance | Same response body, status and timing for known and unknown numbers. Unknown numbers get a decoy challenge row (`user_id` NULL) so attempt limits behave the same. The SMS is sent off the request thread. |
| Session revocation | Reset uses `revokeForPasswordReset` with mandatory transaction participation. Refresh token revocation rolls back with the password. Socket closure occurs after commit. Standalone revocations retain `REQUIRES_NEW`. Access JWTs remain valid up to their configured TTL. |
| Tenant isolation | User and organization come from the challenge row only. |
| Audit | Add `/api/v1/auth/forgot-password` to `AuditLogInterceptor.SENSITIVE_PATHS`. `PasswordResetService` also records `PASSWORD_RESET_REQUESTED`, `PASSWORD_RESET_OTP_FAILED` and `PASSWORD_RESET_COMPLETED` with user ID and IP. Never the OTP, token, password or full phone number. |
| Logging | Mask phone numbers (`******3210`). Remove the DEBUG line in `SmsService` that logs the message body. |
| Fail closed | With recovery enabled but `sms.provider: none`, send/resend return `503 SMS_UNAVAILABLE` for all valid numbers. Allow an already verified user to complete reset during a transport outage. Never simulate production delivery. |

### 6.1. Transaction boundaries

- Serialize issuance, verification and reset by phone HMAC in PostgreSQL, including concurrent first requests (transaction-scoped advisory lock, then re-read rows). Use database time. Generate the UUID before computing the OTP HMAC; `BaseEntity` otherwise assigns it only at persist time.
- Bind a real challenge to the current credential using a separate, domain-separated HMAC over the challenge ID and existing password hash. Recheck it under a user row lock at verify and reset. Any intervening admin reset, forced change or user password update makes the challenge unusable. Never copy the BCrypt hash into recovery storage.
- Verify once: check state, expiry and attempt count under lock. Commit failed-attempt increments and lockout **before** mapping the result to an HTTP error; throwing a runtime exception inside the transaction would normally roll them back. Success sets `verified_at`, the token digest and a new five-minute token expiry atomically.
- Reset once: require a verified, unconsumed, non-invalidated row and check **token** expiry independently of OTP expiry. Lock and revalidate the account, write the password and consume the token together. Invalidate sibling challenges. Dispatch callbacks only after commit; catch executor rejection so a committed reset cannot surface as an HTTP failure.
- Apply the same public rate-limit body and `Retry-After` to filter and service denials. The existing filter's generic `429` bypasses `GlobalExceptionHandler`; explicitly test that path. Keep secrets out of DTO string representations, validation errors, analytics and audit payloads.

---

## 7. Database

Migration: `database/migrations/V66__password_reset_challenges.sql` is authoritative, including the state checks and phone index. Schema overview:

```sql
CREATE TABLE IF NOT EXISTS password_reset_challenges (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                 UUID,
    organization_id         UUID REFERENCES organizations(id) ON DELETE CASCADE,
    phone_hash              VARCHAR(64) NOT NULL,
    credential_binding      VARCHAR(64),
    otp_hash                VARCHAR(64) NOT NULL,
    expires_at              TIMESTAMPTZ NOT NULL,
    failed_attempts         INT NOT NULL DEFAULT 0,
    verified_at             TIMESTAMPTZ,
    reset_token_hash        VARCHAR(64),
    reset_token_expires_at  TIMESTAMPTZ,
    consumed_at             TIMESTAMPTZ,
    invalidated_at          TIMESTAMPTZ,
    request_ip              VARCHAR(45),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_prc_user_organization FOREIGN KEY (user_id, organization_id)
        REFERENCES users (id, organization_id) MATCH FULL ON DELETE CASCADE,
    CHECK ((user_id IS NULL AND organization_id IS NULL AND credential_binding IS NULL)
        OR (user_id IS NOT NULL AND organization_id IS NOT NULL AND credential_binding IS NOT NULL)),
    CHECK (failed_attempts BETWEEN 0 AND 3)
);

CREATE INDEX IF NOT EXISTS idx_prc_phone_created
    ON password_reset_challenges (phone_hash, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_prc_created_at
    ON password_reset_challenges (created_at);
CREATE INDEX IF NOT EXISTS idx_prc_user
    ON password_reset_challenges (user_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_prc_reset_token_hash
    ON password_reset_challenges (reset_token_hash)
    WHERE reset_token_hash IS NOT NULL;
```

- `id` is the `challengeId` returned to the client.
- V66 adds a unique index on `users(id, organization_id)` before creating the table. The composite foreign key requires a matching account and tenant, or two NULLs for a decoy.
- `phone_hash` is an HMAC of the normalized number. It drives the cooldown and send limits without storing the number for decoys.
- The same migration adds `idx_users_phone_normalized` from section 4.
- Per-phone limits come from this table and survive restarts. Redis handles shared admission and spend ceilings, not OTPs or reset tokens.
- Password update, token consumption and invalidation of other open challenges happen in one `@Transactional` method.
- A `@Scheduled` cleanup deletes rows older than 30 days.
- `UserErasureService` gets a `DELETE FROM password_reset_challenges WHERE user_id = ?`.

---

## 8. Implementation phases

### Phase 1 — SMS provider and schema

Objective: be able to send a real SMS and store challenges.

- Implement the 3Bits adapter and validated configuration from section 2.1 behind `SmsService`. Leave disabled by default.
- Implement the supplied seven-field HTTP GET contract with default outcome handling.
- Stop logging message bodies and full phone numbers in `SmsService`.
- Use a fresh internal `dispatchId` for each SMS attempt. Never send it to 3Bits. Staging Compose passes SMS and recovery environment variables to the backend only; both features default to disabled.
- Add the section 7 migration, the `PasswordResetChallenge` entity (extends `BaseEntity`) and `PasswordResetChallengeRepository`.
- Add configuration under `auth.password-reset.*` (OTP TTL, attempts, cooldown, send limits, HMAC secret).
- Tests: mock HTTP server with synthetic credentials; verify exactly seven parameters, missing configuration, decoded template equality, leading zeros, ambiguous HTTP 200 bodies, non-2xx, timeouts, redirects, redacted logs and disabled configuration. Test repository queries against PostgreSQL.

### Phase 2 — Backend: send and resend OTP

Objective: issue challenges safely.

**Configuration and checks:** Keep `PASSWORD_RESET_ENABLED=false` outside isolated tests until staging verification. Enabling requires the HMAC secret plus positive `PASSWORD_RESET_SENDS_PER_MINUTE`, `PASSWORD_RESET_COMPLETIONS_PER_MINUTE` and `PASSWORD_RESET_DAILY_SMS_BUDGET` (all default to zero). Keep `PASSWORD_RESET_PER_IP_ENABLED=false` until the deployed proxy preserves distinct client addresses. `SMS_PROVIDER=none` rejects sends even when recovery is enabled.

Redis uses shared, expiring 60-second admission windows and a 24-hour OTP reservation window starting with the first reservation. Both endpoints share counters. The daily budget counts eligible and decoy issuances after phone limits pass, not confirmed deliveries; reservations are not refunded on rollback or failed delivery. PostgreSQL separately enforces rolling phone limits. Redis unavailability fails closed. These counters cover OTP requests only; password-change notices are not sent in Phase 2.

`Retry-After` rounds up and uses the longest exhausted window in each admission check. The cooldown must be shorter than the five-minute challenge lifetime. The lifetime starts at insertion, after the budget and recipient checks. Decoys never enter the SMS queue. Workers recheck the active challenge after resolving the recipient and skip replaced, expired or locked challenges. A message already submitted to 3Bits cannot be recalled.

Use `BR05_TEST_PG_PORT` for a disposable local PostgreSQL 15 cluster and `RECOVERY_TEST_REDIS_PORT` for a disposable local Redis 7 instance when running the backend tests. The issuance suite runs the relevant migrations in an isolated schema, with the SMS service mocked. The Redis suite uses a unique key prefix. No real SMS is needed.

- `PasswordResetController` (`/api/v1/auth/forgot-password`), thin, delegating to `PasswordResetService`. Keep the public rollout switch off; exercise this phase with test configuration only.
- Request/response records in `dto/auth/`.
- Phone normalization and lookup per section 4.
- Cooldown, send limits, decoy challenges, invalidation of the previous challenge.
- SMS dispatched after commit on a bounded executor (`@EnableAsync` is not enabled today; add a dedicated `TaskExecutor`).
- Add proxy-aware admission and SMS budget controls from section 6. Validate the client IP seen through the deployed proxy before enabling per-IP limits.
- `PasswordResetException` with a `code`, mapped in `GlobalExceptionHandler` to 400/429/503.
- Tests: known, unknown, ambiguous, inactive and locked accounts return the same response; cooldown; hourly and daily limits; `RateLimitFilterTest` additions.

### Phase 3 — Backend: verify OTP and reset password

Objective: complete the server-side flow.

Verification and reset share a separate Redis admission window (`PASSWORD_RESET_COMPLETIONS_PER_MINUTE`, optional additional 10/min per IP). They do not depend on SMS availability. Verification issues a 43-character unpadded Base64URL token; only its SHA-256 digest is stored. The OTP and token expire independently. Failed guesses and their audit records commit before the error is returned.

Login, refresh rotation, forced password change and reset coordinate on the user row. Recovery locks the phone first. After BCrypt processing, reset locks the user and linked eligibility records and rechecks the organization, role, registered phone and credential binding before consuming the token. A reset does not issue login credentials. The best-effort notice worker rechecks the verified phone binding after commit and skips changed or erased recipients. Existing access JWTs expire normally. The scheduled cleanup removes up to 1,000 challenges older than 30 days every five minutes; erasure also deletes linked challenges.

- `verify-otp`: atomic attempt counting, expiry, single use, reset-token issue.
- `reset-password`: atomically validate and consume the token, save the BCrypt hash, clear `mustChangePassword` for a customer-chosen non-default password, revoke sessions and invalidate other challenges. Do not issue a login token pair.
- Trigger the password-changed notice after commit per section 2.1. Test rollback, concurrent token submissions and provider failure.
- Audit records and `SENSITIVE_PATHS` entry.
- Cleanup scheduler and `UserErasureService` change.
- Tests: correct OTP; wrong OTP increments the counter; third failure locks; expired; reused; `004821`-style leading zeros; expired and reused reset token; old password rejected and new password accepted by `AuthService.login`; refresh tokens revoked; controller tests in the style of `AuthControllerTest`.

### Phase 4 — Mobile: entry point, mobile number and OTP screens

Objective: reach a verified state in the app.

Phase 4 ends at “Mobile number verified” with a return to Login, not a password-change confirmation. The reset token stays in the auto-disposed notifier until expiry or exit. Both recovery routes and the login link are excluded from release builds while Phase 5 is pending. Test with an isolated API via `--dart-define=API_BASE_URL=...`, not a live SMS account.

Phase 4 verification review: fixed stale retry deadline surviving challenge teardown, and a restart call that could hit a disposed notifier after route exit. Confirmed reset-token format (43-char base64url) and error-code contract match the backend, deadline-based timers survive suspension, 401s on recovery endpoints never touch secure storage or token refresh, and deep links to the verify route without a live challenge restart at the entry screen.

- Login screen: right-aligned "Forgot Password?" text link below the password field, `LoginTheme` green, minimum 48dp tap target. Navigate with `context.push('/forgot-password')`.
- `app_router.dart`: add `/forgot-password` and `/forgot-password/verify` for signed-out users only. Keep the login link hidden in release builds until Phase 5. Use `context.push()` for drill-down. Preserve force-update, splash and mandatory `/set-password` precedence; signed-in users without a mandatory change return to `/app/machines`.
- `AuthInterceptor`: bypass bearer injection and token refresh/replay for the four recovery POSTs. Do not automatically retry mutations after a network timeout.
- `features/auth/pages/forgot_password_page.dart`: `+91` prefix, 10-digit field, Send OTP, Back to Login.
- `features/auth/pages/otp_verification_page.dart`: 6-digit numeric string input with `AutofillHints.oneTimeCode`, masked number (`******3210`), Proceed, resend countdown driven by `resendAfter`, change-number action.
- `features/auth/providers/password_reset_provider.dart`: auto-dispose Riverpod notifier with explicit states (idle, sending, OTP sent, verifying, verified, resetting, success, error). API calls go through a service class, never from widgets.
- Extract the private `_fieldDecoration` from `login_page.dart` into a shared widget so the new screens reuse it.
- New `ValidationErrorCode` values (10-digit mobile, 6-digit OTP) and error-code mapping for the backend `code` values. No raw exception text is shown.
- Strings added to `app_en.arb`, `app_hi.arb` and `app_mr.arb` with identical keys and order; run `flutter gen-l10n`.
- Regenerate the login golden (`login_screen_golden_test.dart`).
- Keep one provider alive across the recovery routes. Replace the challenge ID and clear OTP input on resend. Derive timers from deadlines on resume, respect `Retry-After`, and ignore late results after exit or number change. Restart at entry if a deep link or process restart lacks the required state.
- Tests: widget tests for both screens; provider unit tests; extend `auth_redirect_test.dart` and `update_redirect_test.dart` with recovery paths. Test unexpected `401` without refresh, logout or replay.

### Phase 5 — Mobile: new password and success

Objective: finish the flow.

- Register `/forgot-password/reset` with the same routing guards. `features/auth/pages/reset_password_page.dart`: New Password and Confirm Password with show/hide, length rules and mismatch validation. Reachable only with a live reset token in memory. An expired token restarts recovery; Back must not reopen a used OTP.
- Success view: "Password Reset Successful", Back to Login using `context.go('/login')`.
- The reset token lives only in provider memory. It is never written to `FlutterSecureStorage`, shared preferences, logs or analytics. Controllers and provider state are cleared on exit and on success.
- Buttons are disabled while a request is in flight.
- Keep login and mandatory-change validators unchanged. Add a recovery validator using `runes.length` and `utf8.encode(value).length`. Localize all new copy and error states in English, Hindi and Marathi. If the final response is lost, suggest trying the new password at login before restarting; never claim success or automatically resubmit.
- Tests: widget tests for validation, mismatch, success and error states.

Phase 5 implementation review: the new-password screen consumes the in-memory reset token exactly once per user action. Unicode length validation mirrors the backend (`runes.length` code points, 72 UTF-8 bytes) so the app never offers a password the server would reject. A lost response is never auto-resubmitted: a network failure marks the outcome as uncertain, and if a manual retry then reports the token consumed, the user is told the password may already be changed and directed to login instead of falsely claiming failure. `PASSWORD_NOT_ALLOWED` keeps the token valid so the user can choose a different password. All three recovery routes and the login link are now compiled into release builds. Routing guards: `/forgot-password/reset` requires a live token or success state; deep links without state restart at the entry screen. Tests cover Unicode boundaries (Devanagari, astral emoji), mismatch, success, token reuse/expiry, ambiguous outcomes, double-submit prevention and restart behavior; full suite green.

Phase 5 verification review: fixed three gaps. (1) System back navigation from the new-password screen during submission or after a terminal outcome leaked onto the OTP screen whose challenge was already consumed, stranding the user on a dead form — terminal and in-flight states now block popping and route to Login instead. (2) The ambiguous-outcome detection was over-conservative: because the backend validates the reset token before comparing passwords, a `PASSWORD_NOT_ALLOWED` response after a network failure proves the first attempt never committed, so the ambiguity flag is now cleared and a later invalid-token failure is correctly reported as a genuine expiry. (3) The masked phone and verified state survived a successful reset in provider memory; success now clears the session markers.

### Phase 6 — QA and release

- Run the acceptance matrix in staging with a mock provider. After transport risk review, confirm receipt of both messages manually on authorized test numbers; a 2xx response is not evidence of receipt.
- `flutter analyze` (baseline 65 info lints), `flutter test`, backend test suite.
- Deploy migration and backend with recovery disabled. Verify infrastructure, account eligibility counts, both SMS templates and the full app journey in staging. Enable the backend before publishing the app through Play Console.
- Monitor OTP send failures, `OTP_LOCKED` and `OTP_RATE_LIMITED` counts, and reset completions.
- Rollback: disable recovery across replicas, cancel pending OTP dispatch, invalidate outstanding challenges, retain the additive schema and verify login still works. Already installed clients must handle `RECOVERY_DISABLED` with a localized message and Back to Login.

Phase 6 local release-gate results: backend suite green — 995 tests, 0 failures, 0 errors against disposable PostgreSQL 15 and Redis 7.4.11. Flutter suite green — 719 tests. `flutter analyze` at the documented baseline of 65 info-level lints with no errors. Kill-switch compliance gap fixed: `RECOVERY_DISABLED` now tears down the in-progress flow at any step (send, verify or reset) and every recovery screen offers only a localized message with Back to Login — retrying a disabled feature is no longer possible; regression test covers all three steps. Teardown states now also drop the masked phone from memory. The two migration-chain tests and one performance test remain skipped locally: Windows Application Control blocks loading `postgis-3.dll` in the portable cluster (environment restriction, not a code issue) — verify the migration chain in the PostGIS-enabled staging environment as planned.

**Remaining items require the user's staging/production access and cannot be automated locally:** live SMS delivery verification on authorized test numbers with 3Bits credential rotation and plaintext-transport risk review; staging deployment with recovery disabled followed by the full app journey; production proxy verification before enabling per-IP limits; production rate/spend limit configuration; Play Console publishing; and operational monitoring of audit events (`PASSWORD_RESET_REQUESTED/OTP_FAILED/OTP_VERIFIED/COMPLETED` rows plus SMS dispatch outcome logs carry dispatch IDs and latencies).

---

## 9. Acceptance criteria

| Test case | Expected result |
|---|---|
| Eligible registered mobile number | `200` with `challengeId`; exact 6-digit OTP template submitted after commit. |
| Unknown mobile number | Same `200` body shape; no SMS; no disclosure. |
| Number shared by two organizations | Same `200`; no SMS; warning logged. |
| Inactive or locked account, or inactive organization | Same `200`; no SMS. |
| Empty or malformed mobile number | Rejected on client and server (`400`). |
| Correct OTP within 5 minutes | Reset token issued. |
| OTP with leading zeros (for example `004821`) | Accepted when correct. |
| OTP of 4, 5 or 7 digits, or containing non-digits | Rejected by validation. |
| Wrong OTP | `OTP_INVALID`; failed-attempt count increases. |
| Third wrong OTP | `OTP_LOCKED`; challenge unusable even with the correct OTP. |
| Expired OTP | `OTP_EXPIRED`. |
| OTP reused after success | Rejected. |
| Resend before 60 seconds | `429 OTP_RATE_LIMITED`. |
| Resend after cooldown | New OTP and `challengeId`; the previous OTP no longer works. |
| Fourth OTP request within an hour | `429 OTP_RATE_LIMITED`. |
| Password shorter than 8 characters | Rejected on client and server. |
| Password mismatch | Submission blocked in the app. |
| Valid reset token and password | Password hash updated. |
| Expired or reused reset token | `RESET_TOKEN_INVALID`. |
| Reset token used as a Bearer token | Rejected by normal APIs. |
| Old password after reset | Login fails. |
| New password after reset | Login succeeds. |
| Existing sessions | Refresh tokens revoked; WebSocket sessions closed. |
| Disabled or globally unavailable SMS | Same `503` for all valid send/resend requests. |
| Individual OTP rejection or timeout | Generic `200` unchanged; no delivery claim or automatic retry; resend available after cooldown. |
| Successful reset | One notice dispatched after commit using the exact password-changed template. |
| Failed reset, rollback or token replay | No notice dispatched. |
| Notice fails | Password remains changed; app shows reset success; failure recorded without sensitive data. |
| Registered number changes during recovery | Original challenge cannot authorize reset or send to the new number. |
| Mixed customer/admin role, inactive customer, login ID mismatch or duplicate | Generic response, no SMS and no usable recovery credential. |
| Parallel first sends, resends, guesses, verification and reset submissions | Phone limits cannot be exceeded; only one live challenge, one token and one committed reset. Failed attempts persist after HTTP errors. |
| Verify near OTP expiry | Token receives its own full five minutes; expired OTP cannot be verified. |
| Admin or forced password change between steps | Old challenge and reset token fail; changed password remains intact. |
| Shared proxy, distinct clients and multiple backend replicas | No accidental 5/min global limit; total admission and SMS spend remain bounded. Check `Retry-After` on filter and service responses. |
| Concurrent login/refresh during reset | No usable refresh session derived from the old credentials survives reset. Block rollout if the race test fails. |
| Default, current, blank or over-72-byte password | Rejected without consuming a valid token. Include multibyte input and the exact byte boundary. |
| Force update, mandatory change, deep links, background, restart and Back | Gates retain priority; missing state restarts safely; no token in URLs or storage. |
| Disabled rollout and transport outage | All routes respect the kill switch; transport-only outage does not undo or prevent a verified reset. |
| Languages | All new strings present in English, Hindi and Marathi. |
| Regression | Existing login, refresh and logout behave as before. |

---

## 10. Decisions and release gates

The owner approved the proposed customer eligibility, password policy, 30-day retention and four pre-login recovery POSTs. Live rollout requires verified proxy behaviour, agreed traffic and daily spend limits, and passing section 9 tests.

1. **3Bits onboarding.** HTTP-only GET and default response handling selected; both templates approved. Rotate credentials, review plaintext transport risk and verify both messages on authorized test devices. No balance or delivery-report integration.
2. **Who can use the flow.** This plan limits it to `customer`-role users. Admin and super-admin accounts would be excluded, because an SMS OTP is a weak recovery factor for privileged accounts.
3. **Phone drift.** Confirm the support process for reconciling mismatches. Block recovery until the registered number is verified and corrected.
4. **Shared numbers.** A number registered in two organizations is not eligible. Login by phone has the same ambiguity today (`UserRepository.findByEmail` returns a single result).
5. **Password policy.** Recovery-only minimum of 8 characters, BCrypt byte limit, and rejection of the default and current password.
6. **Notification reliability.** Confirm whether best-effort confirmation is acceptable or a durable notice outbox is required. Use a fake SMS client for local tests; never log OTPs.
7. **Retention.** Keep challenge rows for 30 days.

---

## 11. Definition of done

A customer can request a 6-digit OTP, verify it within five minutes, set a new password and return to Login. Both supplied SMS templates pass staging checks. The confirmation is triggered only after commit. The old password no longer works and the new one does. OTPs and reset tokens cannot be reused, limits hold, refresh tokens are revoked and WebSockets close. Existing access tokens expire normally. Audit and regression checks pass without exposing secrets.

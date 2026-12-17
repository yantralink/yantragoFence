# Forgot Password (SMS OTP) — Implementation Plan

**Status:** Draft for product/architecture approval  
**Created:** 14 December 2026  
**Source:** `YantraGO_Forgot_Password_Implementation_Plan.docx`, revised against the YantraGO codebase  
**Scope:** Let a mobile-app customer reset a forgotten password using a **4-digit OTP** sent by SMS to the mobile number already registered on the account.

This is a production feature. Follow `AGENTS.md` rule 20: implement one phase at a time, stop after each phase, and wait for user approval before starting the next phase.

---

## 1. Changes from the original document

| # | Original document | Revised for this codebase |
|---|---|---|
| 1 | Six-digit OTP | **Four-digit OTP** (`0000`–`9999`, leading zeros kept). Attempt and send limits are tightened to compensate — see section 6. |
| 2 | MSSQL (`BIGINT IDENTITY`, `UNIQUEIDENTIFIER`, `DATETIME2`, `BIT`) | PostgreSQL 15 with a Flyway migration in `database/migrations/`. UUID primary key, `TIMESTAMPTZ`, `BOOLEAN`, snake_case names. |
| 3 | Routes under `/api/auth/...` | Routes under `/api/v1/auth/forgot-password/...`. |
| 4 | Responses wrapped in `{ "success": true, ... }` | No `success` envelope. Success returns a plain DTO; errors use the `GlobalExceptionHandler` shape `{ timestamp, status, error, message }` plus a `code` field. |
| 5 | "Argon2id or bcrypt" | BCrypt only, through the existing `PasswordEncoder` bean. Do not introduce Argon2id; existing hashes are BCrypt. |
| 6 | "Send the OTP using the configured SMS gateway" | There is no working SMS gateway. `SmsService` is a stub that returns a mock message ID. A real provider integration is new work (Phase 1). |
| 7 | "Look up the account using the registered mobile number" | Phone numbers are not unique or normalized in the database. Lookup rules are defined in section 4. |
| 8 | `send-otp` response has no `challengeId`, but `verify-otp` needs one | `send-otp` always returns a `challengeId`, for unknown numbers too, so the response does not reveal whether the account exists. |
| 9 | "Rate limit by account, IP and device" | Rate limit by phone number and IP. The mobile app sends no device identifier today, so device-based limiting is dropped. |
| 10 | "Revoke existing sessions according to the session architecture" | Call the existing `SessionRevocationService.revokeAllSessions(userId)`. |
| 11 | Password policy unspecified (example `Example@2026`) | Minimum 8, maximum 128 characters, matching `CreateUserRequest`. No complexity rule exists today; none is added. |
| 12 | Flutter state handling described generically | Riverpod provider, go_router routes, localized strings in `en`/`hi`/`mr`, golden baseline update — see section 8. |
| 13 | Timeline assumes the SMS gateway can be reused | That assumption is false (row 6). The team should re-estimate; the original table is not carried over. |

---

## 2. Current state

### Backend

- `AuthController` / `AuthService` — login, refresh, logout, logout-all, `/me`. No password-reset or OTP code exists.
- `SecurityConfig` — `/api/v1/auth/**` is already `permitAll()`, so the new endpoints need no security-config change.
- `RateLimitFilter` — in-memory Bucket4j, per IP. It has dedicated buckets for `/auth/login` (10/min) and `/auth/refresh` (20/min) and a general 100/min limit.
- `SessionRevocationService.revokeAllSessions(userId)` — revokes all refresh tokens and closes the user's WebSocket sessions. Access tokens stay valid until they expire (15 minutes).
- `SmsService.sendSms(phone, message)` — stub. It logs the full message body at DEBUG and the full phone number at INFO, and returns a mock ID. `application.yml` has `sms.provider: none | twilio | msg91` but no provider code.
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
- `mobile/lib/routing/app_router.dart` — the redirect sends every unauthenticated location except `/login` and `/splash` to `/login`.
- `mobile/lib/core/network/interceptors/auth_interceptor.dart` — skips the `Authorization` header only for `/auth/login`, and tries a token refresh on any `401`.
- `Validators.password` requires 6 characters (login form); the backend requires 8 on user creation.
- `mobile/test/features/login_screen_golden_test.dart` has a golden baseline of the login screen.

### Admin web

- No forgot-password flow. Out of scope for this plan.

---

## 3. User journey

| Step | User action | System behaviour |
|---|---|---|
| 1. Request OTP | Tap "Forgot Password?", enter the registered mobile number, tap Send OTP. | Backend creates a 5-minute challenge and sends a 4-digit OTP by SMS. |
| 2. Verify OTP | Enter the 4-digit OTP, tap Proceed. | Backend validates the OTP and returns a short-lived, single-use reset token. |
| 3. Reset password | Enter New Password and Confirm Password, submit. | Backend stores the new BCrypt hash, consumes the token and revokes all sessions. |
| 4. Done | See "Password Reset Successful", tap Back to Login. | App returns to Login. The user is not signed in automatically. |

---

## 4. Account lookup rules

1. Normalize the input: strip every non-digit, then keep the last 10 digits. Reject anything that is not exactly 10 digits starting with 6–9.
2. Match users whose normalized `users.phone` equals the input. `users.phone` is the number the OTP is sent to.
3. The user must have the `customer` role, `is_active = true`, `is_locked = false`, and an active organization. A reset never unlocks or reactivates an account.
4. If no user matches, or more than one matches (same number in two organizations), send no SMS. The API response is identical in all cases.
5. The account to update is always taken from the challenge row on the server. The client never sends a `userId` or `organizationId`.

Add an expression index for the lookup:

```sql
CREATE INDEX IF NOT EXISTS idx_users_phone_normalized
    ON users (right(regexp_replace(phone, '\D', '', 'g'), 10))
    WHERE phone IS NOT NULL;
```

Before rollout, run a data check for customer users whose phone does not normalize to 10 digits and for numbers shared by more than one active customer user. Those users cannot use the feature until the data is corrected.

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
  "message": "If an account exists for this number, an OTP has been sent."
}
```

### 5.2 `POST /verify-otp`

Request (`otp` validated with `^\d{4}$`):

```json
{ "challengeId": "5d0c1a0e-6f0b-4c53-9a3b-2f6c1b9f4d11", "otp": "0482" }
```

Response `200`:

```json
{ "resetToken": "<opaque token>", "expiresIn": 300 }
```

### 5.3 `POST /reset-password`

Request:

```json
{ "resetToken": "<opaque token>", "newPassword": "<8-128 characters>" }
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

Response `200`: same shape as `send-otp`, with a **new** `challengeId`. The previous challenge is invalidated.

### 5.5 Errors

Errors use the standard body with a machine-readable `code`, following the `CommandInProgressException` precedent, so the app can localize them.

| HTTP | `code` | When |
|---|---|---|
| 400 | (validation) | Malformed mobile number, OTP not 4 digits, password outside 8–128. |
| 400 | `OTP_INVALID` | Wrong OTP, or unknown `challengeId`. |
| 400 | `OTP_EXPIRED` | Challenge older than 5 minutes, already used, or replaced by a resend. |
| 400 | `OTP_LOCKED` | Third wrong attempt on the challenge. The user must request a new OTP. |
| 400 | `RESET_TOKEN_INVALID` | Reset token unknown, expired or already used. |
| 429 | `OTP_RATE_LIMITED` | Resend cooldown or send limit hit. Include `Retry-After`. |

These endpoints must never return `401`: the mobile `AuthInterceptor` reacts to any `401` with a token refresh.

---

## 6. Security requirements

A 4-digit OTP has only 10,000 values, so the limits below are mandatory, not tunable defaults.

| Control | Required behaviour |
|---|---|
| OTP generation | `SecureRandom`, 4 digits, zero-padded string. |
| OTP lifetime | 5 minutes, checked on the server. |
| Wrong attempts | Maximum **3** per challenge; the third failure invalidates it. The counter is incremented with a conditional `UPDATE` so parallel guesses cannot exceed the limit. |
| Resend cooldown | 60 seconds per phone number. |
| Send limit | Maximum 3 OTPs per phone number per hour and 5 per 24 hours (`send-otp` and `resend-otp` combined). Worst case is 15 guesses per day, a 0.15% chance of a correct guess. |
| IP limits | New buckets in `RateLimitFilter`: `send-otp` + `resend-otp` 5/min, `verify-otp` + `reset-password` 10/min. |
| One active challenge | Issuing a new OTP invalidates any earlier open challenge for that phone number. |
| OTP storage | HMAC-SHA256 of `challengeId + otp` with a server secret from an environment variable. A plain hash of 4 digits is reversible by trying all 10,000 values. Never store or log the OTP. |
| Reset token | 32 random bytes, Base64URL. Opaque, not a JWT, so `JwtAuthFilter` cannot accept it. Stored as SHA-256 (`JwtService.hashToken`). Valid 5 minutes, single use. |
| Password storage | BCrypt via the `PasswordEncoder` bean. |
| Enumeration resistance | Same response body, status and timing for known and unknown numbers. Unknown numbers get a decoy challenge row (`user_id` NULL) so attempt limits behave the same. The SMS is sent off the request thread. |
| Session revocation | `SessionRevocationService.revokeAllSessions(userId)` after the password is saved. |
| Tenant isolation | User and organization come from the challenge row only. |
| Audit | Add `/api/v1/auth/forgot-password` to `AuditLogInterceptor.SENSITIVE_PATHS`. `PasswordResetService` also records `PASSWORD_RESET_REQUESTED`, `PASSWORD_RESET_OTP_FAILED` and `PASSWORD_RESET_COMPLETED` with user ID and IP. Never the OTP, token, password or full phone number. |
| Logging | Mask phone numbers (`******3210`). Remove the DEBUG line in `SmsService` that logs the message body. |
| Fail closed | With `sms.provider: none` in the `prod` profile, `send-otp` does not report an SMS as sent. |

---

## 7. Database

Migration: `database/migrations/V61__password_reset_challenges.sql`. `V60` is the latest migration in the folder; `V58` is reserved for the stale-command backfill described in `COMMAND_SCALING_IMPLEMENTATION_PLAN.md` and must not be reused.

```sql
CREATE TABLE IF NOT EXISTS password_reset_challenges (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                 UUID REFERENCES users(id) ON DELETE CASCADE,
    organization_id         UUID REFERENCES organizations(id) ON DELETE CASCADE,
    phone_hash              VARCHAR(64) NOT NULL,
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
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_prc_phone_created
    ON password_reset_challenges (phone_hash, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_prc_expires_at
    ON password_reset_challenges (expires_at);
CREATE UNIQUE INDEX IF NOT EXISTS uq_prc_reset_token_hash
    ON password_reset_challenges (reset_token_hash)
    WHERE reset_token_hash IS NOT NULL;
```

- `id` is the `challengeId` returned to the client.
- `user_id` is NULL for decoy challenges (unknown or ambiguous number).
- `phone_hash` is an HMAC of the normalized number. It drives the cooldown and send limits without storing the number for decoys.
- The same migration adds `idx_users_phone_normalized` from section 4.
- Send limits are counted from this table, so they survive restarts. No Redis keys are needed.
- Password update, token consumption and invalidation of other open challenges happen in one `@Transactional` method.
- A `@Scheduled` cleanup deletes rows older than 30 days (retention to be confirmed).
- `UserErasureService` gets a `DELETE FROM password_reset_challenges WHERE user_id = ?`.

---

## 8. Implementation phases

### Phase 1 — SMS provider and schema

Objective: be able to send a real SMS and store challenges.

- Implement one real provider behind `SmsService`, selected by `sms.provider`. Credentials come from environment variables.
- Register the OTP template (4-digit variable) and sender ID with the provider. In India this requires DLT registration and has lead time.
- Stop logging message bodies and full phone numbers in `SmsService`.
- Add `V61__password_reset_challenges.sql`, the `PasswordResetChallenge` entity (extends `BaseEntity`) and `PasswordResetChallengeRepository`.
- Add configuration under `auth.password-reset.*` (OTP TTL, attempts, cooldown, send limits, HMAC secret).
- Tests: provider client with a mocked HTTP call; repository queries.

### Phase 2 — Backend: send and resend OTP

Objective: issue challenges safely.

- `PasswordResetController` (`/api/v1/auth/forgot-password`), thin, delegating to `PasswordResetService`. Keep it out of `AuthService`, which is already at 298 lines against the 300-line limit.
- Request/response records in `dto/auth/`.
- Phone normalization and lookup per section 4.
- Cooldown, send limits, decoy challenges, invalidation of the previous challenge.
- SMS dispatched after commit on a bounded executor (`@EnableAsync` is not enabled today; add a dedicated `TaskExecutor`).
- New IP buckets in `RateLimitFilter`.
- `PasswordResetException` with a `code`, mapped in `GlobalExceptionHandler` to 400/429.
- Tests: known, unknown, ambiguous, inactive and locked accounts return the same response; cooldown; hourly and daily limits; `RateLimitFilterTest` additions.

### Phase 3 — Backend: verify OTP and reset password

Objective: complete the server-side flow.

- `verify-otp`: atomic attempt counting, expiry, single use, reset-token issue.
- `reset-password`: token validation, BCrypt hash, `revokeAllSessions`, consume token, invalidate other challenges.
- Audit records and `SENSITIVE_PATHS` entry.
- Cleanup scheduler and `UserErasureService` change.
- Tests: correct OTP; wrong OTP increments the counter; third failure locks; expired; reused; `0000`-style leading zeros; expired and reused reset token; old password rejected and new password accepted by `AuthService.login`; refresh tokens revoked; controller tests in the style of `AuthControllerTest`.

### Phase 4 — Mobile: entry point, mobile number and OTP screens

Objective: reach a verified state in the app.

- Login screen: right-aligned "Forgot Password?" text link below the password field, `LoginTheme` green, minimum 48dp tap target. Navigate with `context.push('/forgot-password')`.
- `app_router.dart`: add `/forgot-password`, `/forgot-password/verify` and `/forgot-password/reset`, and allow them for unauthenticated users in the redirect.
- `AuthInterceptor`: skip the `Authorization` header for `/auth/forgot-password`.
- `features/auth/pages/forgot_password_page.dart`: `+91` prefix, 10-digit field, Send OTP, Back to Login.
- `features/auth/pages/otp_verification_page.dart`: 4-digit numeric input with `AutofillHints.oneTimeCode`, masked number (`******3210`), Proceed, resend countdown driven by `resendAfter`, change-number action.
- `features/auth/providers/password_reset_provider.dart`: auto-dispose Riverpod notifier with explicit states (idle, sending, OTP sent, verifying, verified, resetting, success, error). API calls go through a service class, never from widgets.
- Extract the private `_fieldDecoration` from `login_page.dart` into a shared widget so the new screens reuse it.
- New `ValidationErrorCode` values (10-digit mobile, 4-digit OTP) and error-code mapping for the backend `code` values. No raw exception text is shown.
- Strings added to `app_en.arb`, `app_hi.arb` and `app_mr.arb` with identical keys and order; run `flutter gen-l10n`.
- Regenerate the login golden (`login_screen_golden_test.dart`).
- Tests: widget tests for both screens; provider unit tests.

### Phase 5 — Mobile: new password and success

Objective: finish the flow.

- `features/auth/pages/reset_password_page.dart`: New Password and Confirm Password with show/hide, rule text ("at least 8 characters"), mismatch validation. Reachable only in the verified state.
- Success view: "Password Reset Successful", Back to Login using `context.go('/login')`.
- The reset token lives only in provider memory. It is never written to `FlutterSecureStorage`, shared preferences, logs or analytics. Controllers and provider state are cleared on exit and on success.
- Buttons are disabled while a request is in flight.
- The login form's 6-character validator is unchanged; the reset form uses a new 8-character validator.
- Tests: widget tests for validation, mismatch, success and error states.

### Phase 6 — QA and release

- Run the acceptance matrix in section 9 against a non-production environment with the real SMS provider.
- `flutter analyze` (baseline 65 info lints), `flutter test`, backend test suite.
- Deploy migration and backend first, then publish the app through Play Console.
- Monitor OTP send failures, `OTP_LOCKED` and `OTP_RATE_LIMITED` counts, and reset completions.
- Rollback: the backend change is additive; the table can stay in place if the endpoints are disabled.

---

## 9. Acceptance criteria

| Test case | Expected result |
|---|---|
| Registered mobile number | `200` with `challengeId`; SMS with a 4-digit OTP is sent. |
| Unknown mobile number | Same `200` body shape; no SMS; no disclosure. |
| Number shared by two organizations | Same `200`; no SMS; warning logged. |
| Inactive or locked account, or inactive organization | Same `200`; no SMS. |
| Empty or malformed mobile number | Rejected on client and server (`400`). |
| Correct OTP within 5 minutes | Reset token issued. |
| OTP with leading zero (for example `0482`) | Accepted when correct. |
| OTP of 3, 5 or 6 digits | Rejected by validation. |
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
| SMS provider or network failure | Useful error in the app; no false success state. |
| Languages | All new strings present in English, Hindi and Marathi. |
| Regression | Existing login, refresh and logout behave as before. |

---

## 10. Decisions to confirm before Phase 1

1. **SMS provider.** Which provider (MSG91, Twilio, other), sender ID and DLT template. Nothing can be tested end to end without this.
2. **Who can use the flow.** This plan limits it to `customer`-role users. Admin and super-admin accounts would be excluded, because an SMS OTP is a weak recovery factor for privileged accounts.
3. **Phone drift.** `updateCustomer` changes `customers.phone` but not `users.phone` or the login ID. Either sync them (separate change) or accept that the OTP goes to the original number.
4. **Shared numbers.** Confirm that a number registered in two organizations is simply not eligible. Note that login by phone has the same ambiguity today (`UserRepository.findByEmail` returns a single result).
5. **Default password.** Whether `reset-password` should reject `yantrago`, the known default customer password.
6. **Local testing.** Whether the `dev` profile may log the OTP when `sms.provider` is `none`, behind an explicit flag that defaults to off.
7. **Retention.** How long challenge rows are kept before cleanup (30 days proposed).

---

## 11. Definition of done

A customer can request a 4-digit OTP for the registered mobile number, verify it on the server, set a password of at least 8 characters, see the success confirmation and return to Login. The old password no longer works and the new one does. OTPs and reset tokens cannot be reused, brute-force limits hold, all sessions are revoked, every step is audited, and the existing login flow passes regression testing.

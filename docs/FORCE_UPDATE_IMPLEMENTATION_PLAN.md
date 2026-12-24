# YantraGo Android update implementation and release plan

**Status:** Proposed, not implemented. Baseline: `c74e457`, 24 December 2026.
**Scope:** Android phones receiving YantraGo through Google Play.
**Owner:** Product owner approves policy and releases; engineering implements
and verifies changes; the authorized Play/Firebase operator publishes them.

Use this as both the implementation checklist and the release runbook. Follow
`AGENTS.md` rule 20: implement one phase, record evidence, ask the owner to
verify it and explicitly approve the next phase, then stop. This document
does not authorize changes to production, console settings, Git tags or releases.

## 1. Recommendation and customer promise

Use three complementary mechanisms:

| Mechanism | Responsibility | Limitation |
|---|---|---|
| Firebase Remote Config | Owner chooses the oldest supported build, recommended build and emergency off switch | Publishing is not instantaneous on every phone |
| Google Play In-App Updates | Determine what this phone can install and run Google's flexible or immediate update flow | Requires a compatible, eligible installation and user participation |
| Play Console Recovery Tools | Prompt eligible users still running builds without our new code | Dismissible; not a mandatory lock |

**Uploading an AAB does not force an update.** Publishing makes a build
available to eligible accounts. The first release containing this feature
lets us control *later* upgrades. For older installs use section 9.

For routine improvements, offer **Update / Later**. For a critical incompatible
build, show **Update required** only when Play confirms a sufficient update
and a usable immediate flow. Do not block a farmer who cannot obtain it.
Do not silently install software, log someone out, interrupt an outstanding
machine command or treat an update as an acknowledgement of that command.

This is a client-side compatibility policy, not an authorization mechanism.
On a failed check we prefer continued access over an unverified lockout.
If an obsolete client must be denied sensitive APIs, scope that separately
with server-side compatibility and safety requirements. Existing authentication,
RBAC, tenant isolation and command auditing remain unchanged.

**Not included:** a new backend endpoint, database migration, web dashboard,
direct APK download, iOS enforcement, automatic Play publication, or any
change to the BR05 pilot, voltage processing, telemetry or gateway protocols.

## 2. Verified starting point and release prerequisites

Paths are relative to the repository root. Recheck these at implementation time.

| Existing location | Finding and action |
|---|---|
| `mobile/pubspec.yaml` | `1.1.7+15`; Firebase Core/Messaging, Riverpod, `package_info_plus` and `url_launcher` already exist. Remote Config and Play updates need integration. |
| `mobile/android/app/build.gradle.kts` | App ID `com.yantrago.yantrago`; Flutter provides version name and code. Keep this identity. |
| `mobile/lib/main.dart` | Firebase initialization is best-effort. Do not make startup depend on Firebase success. |
| `mobile/lib/app.dart` | Existing resume handling and notification navigation. Coordinate checks here rather than in every page. |
| `mobile/lib/routing/app_router.dart` and `mobile/lib/features/auth/pages/splash_page.dart` | Auth redirects, password reset and splash navigation already exist. Use one update gate covering all navigation paths. |
| `mobile/lib/features/profile/pages/profile_page.dart` | Already reads package information; reuse the platform source. |
| `mobile/lib/features/push/providers/push_notification_provider.dart` | Registration sends hardcoded `1.0.0`. Do not use this field to decide eligibility or measure adoption. |
| `.github/workflows/build-aab.yml` | Manual dispatch or `v*.*.*` tag; overrides build number with `github.run_number`. Uploads a signed-bundle candidate as an artifact. Tag runs also create a public GitHub release. |
| `.github/workflows/build-apk.yml` | Separate workflow counter and split APKs. APK build 141 is not evidence of Play version code 141. |
| `.github/workflows/deploy-staging.yml` | Despite its name, documented as live deployment on `main` pushes. The production-named workflow is disabled. Do not push a planning change just to run CI. |

### Before starting implementation

- [ ] Confirm access to the correct Firebase project and Android app, Remote
  Config publication/rollback permissions, Play Console testing and release
  permissions, and GitHub Actions. Never paste credentials into this document.
- [ ] Record active Play tracks, highest previously used version code across
  tracks and uploads, supported devices/countries, Play App Signing status,
  upload key fingerprint and Recovery Tools eligibility.
- [ ] Identify Play-installed customers versus manually installed APKs. If
  signing certificates or build numbers differ, plan a separate supported
  migration. Never promise that Play can update a sideloaded APK in place.
- [ ] Choose two physical test phones, test accounts, and an authorized bench
  machine. Release builds target live services; do not test commands on
  customer machinery or assume a separate staging server exists.
- [ ] Confirm that a **full block**, including access to machine controls, is
  acceptable for the particular critical release. If not, use optional mode.

Candidate release name: **1.1.8**, subject to checking published releases and
tags. Do not reserve or assume a specific code until Play and CI are checked.

## 3. Configuration contract

Create the following Firebase Remote Config parameters. Use the same safe
defaults in Flutter so missing Firebase configuration is harmless. Publish
related values in **one template version**. Restrict changes to authorized
operators and record who approved each publication.

| Parameter | Firebase type | Default | Meaning |
|---|---|---:|---|
| `android_update_enabled` | Boolean | `false` | Master switch; false releases the gate and suppresses reminders |
| `android_min_build` | Number | `0` | Lowest supported Play version code; 0 means no minimum |
| `android_latest_build` | Number | `0` | Recommended Play code; 0 means no recommendation |
| `android_force_update_enabled` | Boolean | `false` | Permit mandatory enforcement below the minimum |
| `android_optional_update_enabled` | Boolean | `false` | Permit dismissible reminders below the recommendation |
| `android_reminder_hours` | Number | `24` | Reminder interval after dismissal, per offered build |

**Validation:** accept whole, nonnegative build codes within Android's allowed
range (up to 2,100,000,000). Require `min <= latest`, a positive minimum for
force mode and a positive latest value for either prompt. Require actual
boolean values and a whole reminder interval of 1-168 hours. Reject malformed,
missing or inconsistent enabled policies as a unit. Do not combine fields
from different template versions. The master switch being false always wins.
Never interpret an invalid installed build as zero.

Keep strings in local translations, not arbitrary remote HTML or URLs.
Remote Config values are readable by clients. Never store keys, passwords,
phone numbers, IMEIs, user IDs or machine details there.

### Example operator settings (illustrative codes only)

| Situation | Enabled | Min | Latest | Force | Optional | Result for installed code 17 |
|---|---|---:|---:|---|---|---|
| Bootstrap / emergency off | No | 0 | 0 | No | No | Continue |
| Normal release | Yes | 17 | 18 | No | Yes | Offer 18 if available |
| Critical release | Yes | 18 | 18 | Yes | Yes | Require 18 if installable |
| Mixed policy | Yes | 17 | 19 | Yes | Yes | Suggest 19; only builds below 17 require updating |

The installed code comes from `PackageInfo.fromPlatform().buildNumber`.
The version name is for display only. Read Play's offered code only when Play
reports an available or in-progress update. Never derive a version name from
a code; omit the target name if not verified. Never request a downgrade.

## 4. Decision rules and timing

### 4.1 Evaluate in this order

1. Skip enforcement for unsupported platforms, debug builds and non-Play
   distribution unless explicitly testing in an isolated test configuration.
   Confirm distribution and Play eligibility; do not trust a build number
   alone. Unknown source means no hard block.
2. If Play reports an immediate update already in progress, resume Google's
   flow on foreground entry. Re-evaluate policy when control returns. Avoid
   starting a second flow. A policy rollback cannot undo an installed update.
3. If disabled, invalid, expired or missing policy, or no reliable installed
   code, allow normal use. Remove an obsolete gate. Skip unnecessary Play
   requests for builds already current.
4. Ask Play what this signed-in Play account and device can install. If not
   available, incompatible, timed out, or offered code <= installed code,
   allow normal use. Do not send users into a Play Store page showing only
   **Open** with no path forward.
5. If force is enabled and installed code < minimum, require an offered
   code >= minimum and an allowed immediate flow. If either check fails,
   **do not block**. If a sufficient update exists but immediate installation
   is unavailable, offer a non-blocking Play link when allowed, then retry
   later. Do not present a build below the minimum as the solution.
6. Otherwise, if optional is enabled, installed code < latest, offered code
   >= latest, and the reminder is due, offer the flexible flow or store link.
   If the installed code is below the minimum but force is off, optional
   mode still follows the latest-build rule.
7. Otherwise continue normally. No prompt may appear over an outstanding
   control operation; defer until the existing command lifecycle reaches a
   safe point. Do not replay, cancel or mark commands successful.

**Cancellation is not a failed availability check.** If the user cancels a
confirmed mandatory update, return to the required screen, not the dashboard.
On installation error, explain the issue and allow retry. Recheck actual
eligibility before maintaining the block. Do not relaunch automatically in a
loop. An expired policy or confirmed loss of eligibility releases the block.

### 4.2 Lifecycle and performance targets

| Event | Implementation |
|---|---|
| Cold start | Read build and initialize checks alongside existing splash/auth work. Limit additional startup waiting to a 2-second total deadline, not 2 seconds per call. |
| First launch without usable data | Continue normally on timeout; process late results only at a safe foreground checkpoint. |
| Resume from background | Recheck when 1 hour has elapsed since last successful policy fetch; coalesce simultaneous triggers. Check active Play flows independently of this cooldown. |
| Screen change, telemetry, pull-to-refresh | No update-network calls. |
| Optional dismissal | Persist offered code and dismissal timestamp locally. Remind after 24 hours by default; a newer eligible offer can prompt sooner. Never suppress mandatory updates. |
| Return from Play Store / Retry | Re-read installed package and Play availability. Re-evaluate policy, respecting Firebase throttling. |
| While blocked | Listen for policy rollback while foregrounded, refresh on resume/retry, and schedule expiry. Allow exit from the app; Back must not reveal protected screens. |
| Policy freshness | Firebase minimum fetch interval 1 hour; maximum enforcement age 1 hour from the last verified successful fetch. Cached reads must not extend that age. |
| Timeouts and failures | No new hard block on failed checks. Discard stale async results, reject invalid future timestamps and bound retries. Never clear session tokens. |

Use Firebase's fetch status and last successful fetch timestamp, not simply
the return value of `fetchAndActivate()` (unchanged values are possible).
Do not enforce a cached minimum without a current Play eligibility check.
Use a real-time config listener while blocked for faster rollback if supported;
dispose it when no longer needed. Do not promise instantaneous delivery.
Measure startup latency and requests before and after on the same devices.

## 5. Phase 1 - Policy engine and Firebase integration

**Deliverable:** A tested decision engine behind safe defaults. No visible
prompts or production policy changes.

1. Check Flutter/Dart, Firebase Core, Android SDK, Gradle and Kotlin compatibility.
   Select a stable compatible `firebase_remote_config` release. Review dependency
   age, maintenance, SDK constraints and transitive changes. Commit the app
   lockfile; avoid unrelated package upgrades.
2. Confirm Remote Config API availability and permissions in the intended
   project. Use local fakes for tests; do not enable a global policy for testing.
3. Create the following small units under `mobile/lib/core/update/` (names
   proposed; match existing conventions):

| Unit | Responsibility |
|---|---|
| `update_config.dart` | Immutable policy, defaults and validation |
| `update_decision.dart` | Pure allow/optional/required decision and reason codes |
| `update_service.dart` | Read package info and Remote Config, track freshness, isolate failures |
| `play_update_client.dart` | Interface for availability, permitted flow, installation state and test fakes |
| `update_provider.dart` | Riverpod lifecycle, single active check, reminders and state transitions |

4. Inject a clock and fake config/Play clients for deterministic tests. Store
   only non-sensitive reminder metadata in the existing preferences mechanism.
   No new auth interceptor or YantraGo API request.
5. Add unit coverage for section 10, including incomplete/contradictory policy,
   exact boundaries, code comparisons, timeout races and duplicate checks.

**Exit criteria:** no visible change with defaults; no check blocks login on
failure; deterministic tests pass; dependencies reviewed. Record test results
and request approval for Phase 2.

## 6. Phase 2 - Customer screens and navigation

**Deliverable:** Testable screens driven by fake Play responses, disabled for
production until the real integration is verified.

1. Add `update_required_page.dart` and `update_available_dialog.dart` under
   `mobile/lib/features/update/`. Follow the existing design system, theming,
   button styles, accessibility and Riverpod patterns.
2. Add the following localized copy to `mobile/lib/l10n/app_en.arb`,
   `app_hi.arb`, `app_mr.arb`, with matching key order and metadata. Have
   Hindi and Marathi reviewed by a fluent speaker before release.

| State | Suggested English copy | Actions |
|---|---|---|
| Optional | **Update available** - A new version of YantraGo is available. | Update / Later |
| Required | **Update required** - Update YantraGo to continue using the app. | Update now / Check again |
| Flexible download ready | **Update ready** - Restart YantraGo to finish installing. | Restart / Later |
| Installation failed | **Update could not be completed** - Check your connection and available storage. | Retry / Open Google Play |
| Store unavailable | **Google Play is unavailable** - Please try again later. | Retry; release gate if eligibility cannot be confirmed |

3. Add a single app-level required route with precedence over auth redirects,
   splash timers, password reset, deep links and notification navigation.
   Extend the existing router refresh listener rather than rebuilding the
   router for every provider update. Do not mount a dismissible modal as
   the only mandatory guard.
4. On release of the gate, resolve the current auth state first. Preserve
   mandatory password changes. Revalidate any pending deep link against
   current permissions and session; never replay a machine action.
5. Show optional UI once on a stable screen, not on top of another dialog,
   an ongoing command, login submission or consent prompt. Pause presentation
   while backgrounded. Deduplicate taps and clean up listeners.
6. Test Android Back, screen readers, large text, small screens, light/dark
   themes where supported, all three languages and interrupted navigation.

**Exit criteria:** owner reviews both screens and translations. Widget tests
prove required navigation cannot be bypassed while active, optional dismissal
works, and removal of the policy restores normal auth routing. Stop for Phase 3.

## 7. Phase 3 - Google Play installation integration

**Deliverable:** Real Android update flows with error recovery.

1. Evaluate a maintained Flutter integration against Google's Android App
   Update API. It must expose offered code, allowed flows, cancellation,
   progress or completion, interrupted immediate updates and flexible
   installation completion. If functionality is missing use a narrow Kotlin
   platform channel using the official library, not two competing SDK paths.
2. Keep the Play client behind the Phase 1 interface. Avoid a second check
   while the first is running. Request fresh Play update information before
   retrying a launch; do not reuse consumed update objects.
3. **Optional:** on Update start flexible download if permitted. Permit normal
   operation during download. Restore pending downloaded state on resume.
   Ask the customer to restart only once ready and outside critical actions.
4. **Required:** on Update now start the immediate Play flow. Resume incomplete
   flows on foreground entry. On cancellation return to the gate if still
   valid. On success verify the installed code on the next launch.
5. **Store fallback:** try `market://details?id=com.yantrago.yantrago` then
   `https://play.google.com/store/apps/details?id=com.yantrago.yantrago`.
   Catch launch failures. Never download an APK from a remote policy URL.
6. Test missing Play services, account not owning the app, low storage,
   unavailable flow, failed install, network loss, cancellation and process
   recreation. Do not log tokens, account details or raw exceptions to users.

**Exit criteria:** adapter and lifecycle tests pass; Android release build
compiles. Document anything not yet proven on a Play-installed phone. The
two-build Play test is a mandatory release gate in Phase 5, not something an
ordinary debug APK can establish. Stop for Phase 4.

## 8. Phase 4 - Regression, performance and operational readiness

**Deliverable:** Reviewed release candidate, disabled by default.

Run from `D:\CascadeProjects\yantrago\mobile` in PowerShell:

```powershell
D:\flutter\bin\flutter pub get
D:\flutter\bin\flutter gen-l10n
# Run dart format with only the explicit paths of changed Dart files.
D:\flutter\bin\flutter analyze
D:\flutter\bin\flutter test
D:\flutter\bin\flutter build appbundle --release
```

Use the approved local signing setup if available; otherwise record the local
signing limitation and verify signing in CI. Never copy production keys into
source control. A local build is not the public release artifact.

- [ ] Run the complete section 10 matrix, including local Windows golden
  tests excluded by Linux AAB CI. Do not blindly refresh unrelated baselines.
- [ ] Compare cold start and resume against the existing release on physical
  phones, including poor connectivity and offline. Record median and slow
  starts, request count, bundle size change and any UI delay.
- [ ] Verify no extra YantraGo API traffic, no checks per telemetry packet,
  no duplicate listeners or controller resets, and no extra auth refreshes.
- [ ] Verify login, logout, password reset, notifications, machine list/detail,
  ACC, battery, voltage, fault/charging bulbs, live reconnect and command
  acknowledgement behaviour using fakes or an approved bench setup.
- [ ] Verify no app data or login state is cleared by an in-place upgrade.
- [ ] Review configuration changes, permissions, dependencies and Play Data
  safety disclosures. Avoid adding analytics solely for update checking.
- [ ] Prepare anonymized diagnostics: decision reason, installed/offered codes,
  policy age, prompt outcome and Play result category. Use existing approved
  diagnostics only; Play Console is the baseline adoption source.

**Exit criteria:** no new analyzer errors/warnings, relevant tests/build pass,
no lockout on failed checks, and no unresolved high-impact regression. Record
known baseline failures separately. Stop for release preparation approval.

### Phase 4 results (recorded 2026-12-24)

- Verification sequence: analyze clean (0 errors/warnings, 65-info baseline
  unchanged), 698/698 tests pass, `appbundle --release` builds and is signed
  with the `CN=YantraGO` release certificate (verified via jarsigner).
- Bundle size: 65.13 MB vs yantrago-16.aab 64.73 MB (+404 KB, +0.6%).
- Matrix: T01–T14, T17–T21, T23 automated and passing (T21 accessibility
  added this phase: 320px/200%-text, all three locales, no overflow).
  T15, T16, T22, T24 are inherently device-dependent and move to Phase 5.
- Merged release manifest review: zero new permissions; zero new data
  collection; no analytics added. No diagnostics channel exists in the app,
  so none was created — decision reason codes remain machine-readable
  internally; Play Console is the adoption baseline.
- In-place upgrade review: only two additive SharedPreferences keys
  (`update_dismissed_build`, `update_dismissed_at_ms`); no migrations,
  deletions or renames — login state and preferences structurally safe.
- No per-event update traffic: checks fire only on cold start, resume,
  realtime rollback events and manual retry; Play consultation is skipped
  when the policy cannot enforce.
- MainActivity compatibility with the in_app_update plugin verified
  statically (plain FlutterActivity suffices — the plugin uses the standard
  activity-result registry, not fragments).
- Pending device work (owner): cold-start/resume latency comparison on
  physical phones incl. offline; bench verification of command behavior
  during gate events; T15/T16/T22/T24 via the two-build Play test.

## 9. Phases 5 and 6 - Release runbook

### Phase 5 - GitHub AAB and Play internal verification

**Goal:** Produce and prove the exact signed bundle that will be promoted.

1. Confirm release name, clean intended diff, commit SHA, Play code history,
   workflow counters and release permissions. Review any `main` push impact.
   Prefer approved manual workflow dispatch from the reviewed release ref for
   test artifacts. Do not trigger a live server restart for mobile-only work
   without a reviewed deployment plan.
2. Check the actual CI build number is higher than all previously used Play
   codes before upload. If the counter cannot guarantee this, stop and review
   an explicit monotonic build-code input with validation. Do not guess,
   reuse a Play code or confuse APK and AAB workflow counters.
3. Update the approved version name in `mobile/pubspec.yaml`. The workflow
   overrides the build number, not the version name. Confirm the candidate
   includes server-owned BR05 display support and the intended voltage behaviour.
4. Use **GitHub Actions -> Build Android AAB (Play)**. A manual run produces
   an Actions artifact; a `v*.*.*` tag run also creates a public release.
   Do not run both for the same candidate expecting identical codes. A new
   workflow run can produce a different build. Record run URL and commit.
5. Download `yantrago-aab-<run>` and extract `yantrago-<run>.aab` into
   `release-artifacts/`. Keep the artifact outside Git. Record SHA-256.
6. **Required independent verification:** the current workflow's displayed
   `jarsigner ... | grep ... || true` step is not a blocking signature check.
   Require actual signature verification, absence of unsigned payload entries,
   and matching Play **upload** certificate before upload. Do not confuse this
   with Google's app-signing certificate. Make this CI check blocking before
   relying on automation. Use a trusted, pinned bundletool version.

```powershell
# Replace example paths with the downloaded artifact and approved tool.
$aab = "D:\CascadeProjects\yantrago\release-artifacts\yantrago-<run>.aab"
Get-FileHash $aab -Algorithm SHA256
jarsigner -verify -verbose -certs $aab
keytool -printcert -jarfile $aab
java -jar bundletool.jar validate --bundle=$aab
java -jar bundletool.jar dump manifest --bundle=$aab --module=base
```

Confirm package `com.yantrago.yantrago`, version code/name, supported SDKs,
production API/WebSocket destinations, permissions and signing identity.
Stop if these disagree with the candidate record.

#### Two-build test procedure

1. Get explicit approval for the internal test releases. Produce **A** with the
   new mechanism and **B** with a strictly higher code. Both must include the
   feature. Budget both codes before finalizing the public release. Use the
   same package, signing lineage and intended Play channel.
2. Enroll tester accounts, install A from Google Play and confirm it opens
   with defaults off. Do not substitute the GitHub split APK. Verify the
   Play account owns the app. Disable auto-update only on test phones if
   necessary for a controlled test, restoring it afterward.
3. Make B available to the internal track but do not manually install it.
   Confirm Google Play offers B to each tester. Keep production policy disabled.
   Use a verified tester-only Firebase condition, or an isolated test project
   and equivalent test build if isolation cannot be guaranteed. A Play testing
   track does not itself isolate Remote Config.
4. Phone 1: target A with optional B. Dismiss, relaunch, verify cooldown,
   then test flexible download, restart and retained login.
5. Phone 2: require B. Test cancellation, notification entry, interrupted
   installation and policy rollback while blocked. Re-enable test policy,
   complete the immediate flow, and verify B opens without another prompt.
6. Separately verify upgrade from the current public version to B preserves
   existing data and normal operation. Test installed-source differences when
   relevant. Remove test overrides and record the final template version.
7. Promote the tested B artifact, not a rebuilt copy. If using a release tag,
   plan its run before testing B. A different bundle requires re-verification.

**Exit criteria:** two-device evidence, exact AAB path/hash, successful Play
validation, release notes in supported languages and approval to proceed.
No production rollout or global force switch in Phase 5.

### Phase 6 - Public release, existing customers and subsequent upgrades

**First release containing the feature**

1. Confirm production defaults are disabled and no tester condition leaks.
   Submit the tested B for review. Upload alone is not publication.
2. If the audience size permits, start with 5%, then 25%, then 100%. Review
   each step after at least one normal usage cycle; extend observation if
   traffic is too small. For a small fleet, prioritize named testers and
   direct support confirmation over percentages with little evidence.
3. Check Play Android vitals, crashes/ANRs, login, command acknowledgements,
   update loops, store availability and support reports. Halt on any confirmed
   update lockout, loss of machine access or significant regression.
4. After 100% publication, verify availability on normal, non-tester accounts
   in the intended regions. Keep mandatory mode off for this bootstrap release.
5. For eligible legacy builds open **Play Console -> App bundle explorer ->
   select the old bundle -> Recovery tools -> Prompt users to update**.
   Confirm AAB publishing, Play App Signing and eligibility in the console.
   A newer compatible version must be available on every track containing the
   old build. Review targeting, obtain owner approval, then start the action.
   Users can dismiss; Google may show it again after cold restarts.
6. If unavailable, use normal Play updates and approved customer communications
   linking to the official listing. Do not disable app protection or block
   backend access merely to generate a prompt.

**Every subsequent release**

1. Publish and verify a higher build first. During staged rollout do not
   raise the global minimum. Confirm compatibility, country and device coverage.
2. Publish a single Firebase template with latest set to the verified code,
   optional enabled, master enabled and force off for a routine release.
   Keep any existing critical minimum only if still required and reviewed.
3. For a critical release document the reason, affected codes, safety impact,
   support contact, fallback and rollback owner. Obtain separate approval.
4. After full availability and a stable observation period, set the minimum
   no higher than latest and enable force. Verify on an eligible old phone
   and an up-to-date phone. Confirm a phone without an offer is not trapped.
5. Monitor installs by version in Play Console. Do not rely on the hardcoded
   push registration version. Keep the BR05 pilot decision separate.

**Exit criteria:** release available, representative users verified, adoption
and exceptions recorded, customer support briefed and rollback tested.

## 10. Acceptance test matrix

Use fake policy, clock and Play clients for deterministic tests. Repeat
Play-specific cases on real devices where supported. Numbers are examples.

| ID | Setup / action | Expected result |
|---|---|---|
| T01 | Master disabled with force true | No prompt; release existing policy gate |
| T02 | Missing Firebase, invalid JSON/types, min > latest, fractional or negative code | No lockout; sanitized validation reason |
| T03 | Installed 18, min 18, latest 18 | No prompt |
| T04 | Installed 19, latest 18 | No downgrade |
| T05 | Installed 17, min 17, latest 18, offered 18 | Optional only |
| T06 | Installed 16, min 17, latest 18, offered 17, immediate allowed | Mandatory; offered code satisfies minimum |
| T07 | Installed 16, min 18, offered 17 | No block or false promise of a sufficient update |
| T08 | Installed 17, min 18, force off, optional on, offered 18 | Optional only |
| T09 | Play says no offer, not owned, country/device excluded, or missing Play Store | No hard block |
| T10 | Mandatory threshold met but immediate flow disallowed | No hard block; offer safe fallback if possible |
| T11 | Offline, timeout, throttled fetch, stale cache, clock reversal | Bound startup wait; no new unverified gate |
| T12 | Dismiss optional and reopen before/after cooldown | Suppress until due; new offered build can prompt sooner |
| T13 | Cancel immediate flow or press Back | No dashboard bypass while valid; no automatic relaunch loop |
| T14 | Notification tap, deep link, logged out, password reset | Required route wins; correct auth route after clearance |
| T15 | App killed/resumed during immediate or flexible update | Resume correctly; completed install clears prompt |
| T16 | Low storage, failed install, broken store link | Helpful error, retry and eligibility recheck |
| T17 | Policy disabled remotely while blocked | Gate clears on refresh/expiry, no logout or backend restart |
| T18 | Rapid resume, delayed check completes after new policy, duplicate taps | One active flow; obsolete results ignored |
| T19 | Command pending when a new requirement arrives | No interrupted or repeated command; preserve acknowledged outcome |
| T20 | APK sideload, different signing identity, independent build counter | No inappropriate mandatory Play prompt |
| T21 | English, Hindi, Marathi; accessibility and small screens | No missing translations, clipping or inaccessible controls |
| T22 | Upgrade existing public build to candidate | Login, preferences, alerts and machine functions preserved |
| T23 | Repeated telemetry, navigation and refresh | No update-check traffic per event |
| T24 | Legacy Recovery Tools prompt dismissed | App still usable; verify Google's behaviour separately from our gate |

## 11. Incident and rollback runbook

| Problem | First response | Verification |
|---|---|---|
| Wrong minimum, widespread lockout or no obtainable update | In Firebase publish `android_update_enabled=false` as one reviewed change. Preserve unrelated parameters. | Retry on blocked phone, verify listener/expiry releases it, record propagation time |
| Mandatory policy too aggressive | Disable force; keep optional only if the release is safe | Old eligible build can continue |
| Broken Firebase template | Restore known-good values or roll back a reviewed template version | Check unrelated Firebase settings before and after rollback |
| Bad Play release | Halt further staged distribution where possible; disable update prompts and cancel related recovery actions | Confirm impacted tracks; publish corrected build with higher code |
| Recovery prompt targets wrong old build | Cancel recovery action in Play Console | Confirm targeting is no longer active |
| Device cannot install | Check account, compatibility, storage, Play availability, signing and distribution source | Confirm app remains accessible if there is no valid installation path |

Rolling back a policy does **not** uninstall an installed app. Do not ask
customers to uninstall as the default recovery step. If faulty gate code
ignores configuration, a higher-code corrective Play release may be necessary.
Record times, customer impact and remediation without personal data.

## 12. Effort, ownership and evidence

Indicative engineering effort, not a deadline. Assumes compatible dependencies,
working CI credentials and available test phones. Google review, upload
processing, staged observation, owner approvals and troubleshooting are extra.

| Phase | Planning estimate | Required evidence |
|---|---:|---|
| 1. Policy | 1-2 hours | Contract, dependency review, unit tests |
| 2. Screens | 2-3 hours | Three locales, navigation tests and screenshots |
| 3. Play integration | 2-4 hours | Adapter tests, release compilation, known limitations |
| 4. Regression | 2-3 hours | Test output, performance comparison and risk review |
| 5. AAB and internal verification | 2-4 hours | Two builds, hashes, signing and phone evidence |
| 6. Production rollout | 1-2 hours active work | Track status, monitoring, policy and recovery record |
| **Total** | **10-18 hours active work** | Excludes waiting and any separate deployment workflow changes |

### Owner decisions before rollout

| ID | Decision | Recommended default |
|---|---|---|
| D1 | Is mandatory access restriction acceptable for routine releases? | No, critical incompatibilities only |
| D2 | What if Firebase or Play cannot confirm the update? | Continue normal operation; recheck later |
| D3 | Reminder interval and enforcement expiry | 24 hours and 1 hour respectively |
| D4 | Which channels receive mandatory enforcement? | Eligible Play installs only |
| D5 | Which phones, accounts and bench machine are approved? | Two physical phones; no live customer operations |
| D6 | Which release name and codes? | 1.1.8 candidate; verify both actual codes before upload |
| D7 | Who can publish policy, release, halt and roll back? | Named owner and authorized backup operator |
| D8 | How will a release avoid unrelated production restarts? | Reviewed release ref or separately approved workflow fix |

### Copy this record for each phase or release

```text
Phase / date / operator:
Reviewed commit and CI run:
Release name / actual installed and offered version codes:
AAB path / SHA-256 / upload certificate verified:
Play track / rollout / device eligibility:
Firebase template before and after / rollback target:
Tests passed, failed or skipped with reasons:
Phone verification and observed startup timing:
Known risks / customer impact / rollback owner:
Owner verification and explicit next-phase decision:
```

## 13. Official references

- [Play Console: prompt users on older releases](https://support.google.com/googleplay/android-developer/answer/13812041)
- [Android: version names and version codes](https://developer.android.com/studio/publish/versioning)
- [Google Play In-App Updates overview](https://developer.android.com/guide/playcore/in-app-updates)
- [Implement immediate and flexible updates](https://developer.android.com/guide/playcore/in-app-updates/kotlin-java)
- [Test in-app updates and signing requirements](https://developer.android.com/guide/playcore/in-app-updates/test)
- [Firebase Remote Config for Flutter](https://firebase.google.com/docs/remote-config/flutter/get-started)
- [Real-time configuration and listener lifecycle](https://firebase.google.com/docs/remote-config/flutter/real-time)
- [Firebase template history and rollback](https://firebase.google.com/docs/remote-config/templates)

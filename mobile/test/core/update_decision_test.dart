// Update decision matrix — implements the deterministic core of plan
// section 10 (T01–T10, boundaries and downgrade protection).
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/update/update_config.dart';
import 'package:yantrago/core/update/update_decision.dart';

UpdatePolicy policy({
  bool master = true,
  int min = 0,
  int latest = 0,
  bool force = false,
  bool optional = false,
  int reminder = 24,
}) {
  final parsed = UpdatePolicy.tryParse(
    masterEnabled: master,
    minBuild: min,
    latestBuild: latest,
    forceEnabled: force,
    optionalEnabled: optional,
    reminderHours: reminder,
  );
  expect(parsed, isNotNull, reason: 'test policy must be valid');
  return parsed!;
}

PlayUpdateStatus play({
  bool eligible = true,
  bool available = true,
  int? offered = 18,
  bool immediate = true,
  bool flexible = true,
  bool inProgress = false,
}) => PlayUpdateStatus(
  playEligible: eligible,
  updateAvailable: available,
  offeredBuild: offered,
  immediateAllowed: immediate,
  flexibleAllowed: flexible,
  immediateInProgress: inProgress,
);

UpdateDecision decide(
  UpdatePolicy p, {
  bool expired = false,
  int? installed = 17,
  bool distribution = true,
  required PlayUpdateStatus playStatus,
}) => evaluateUpdate(
  policy: p,
  policyExpired: expired,
  installedBuild: installed,
  playDistribution: distribution,
  play: playStatus,
);

void main() {
  group('UpdatePolicy.tryParse validation', () {
    test('accepts a consistent enabled policy', () {
      final p = UpdatePolicy.tryParse(
        masterEnabled: true,
        minBuild: 17,
        latestBuild: 18,
        forceEnabled: true,
        optionalEnabled: true,
        reminderHours: 24,
      );
      expect(p, isNotNull);
      expect(p!.minBuild, 17);
    });

    test('rejects min > latest', () {
      expect(
        UpdatePolicy.tryParse(
          masterEnabled: true,
          minBuild: 19,
          latestBuild: 18,
          forceEnabled: false,
          optionalEnabled: false,
          reminderHours: 24,
        ),
        isNull,
      );
    });

    test('rejects fractional and negative build codes', () {
      for (final bad in [17.5, -1, 2100000001]) {
        expect(
          UpdatePolicy.tryParse(
            masterEnabled: true,
            minBuild: bad,
            latestBuild: 20,
            forceEnabled: false,
            optionalEnabled: false,
            reminderHours: 24,
          ),
          isNull,
          reason: 'build $bad must be rejected',
        );
      }
    });

    test('rejects string-coerced booleans', () {
      expect(
        UpdatePolicy.tryParse(
          masterEnabled: 'true',
          minBuild: 17,
          latestBuild: 18,
          forceEnabled: true,
          optionalEnabled: false,
          reminderHours: 24,
        ),
        isNull,
      );
    });

    test('rejects force enabled without positive minimum', () {
      expect(
        UpdatePolicy.tryParse(
          masterEnabled: true,
          minBuild: 0,
          latestBuild: 18,
          forceEnabled: true,
          optionalEnabled: false,
          reminderHours: 24,
        ),
        isNull,
      );
    });

    test('rejects reminder outside 1-168 hours', () {
      for (final bad in [0, 169]) {
        expect(
          UpdatePolicy.tryParse(
            masterEnabled: true,
            minBuild: 17,
            latestBuild: 18,
            forceEnabled: false,
            optionalEnabled: true,
            reminderHours: bad,
          ),
          isNull,
        );
      }
    });

    test('master disabled collapses to safe default', () {
      final p = UpdatePolicy.tryParse(
        masterEnabled: false,
        minBuild: 17,
        latestBuild: 18,
        forceEnabled: true,
        optionalEnabled: true,
        reminderHours: 24,
      );
      expect(p, isNotNull);
      expect(p!.isEffectivelyDisabled, isTrue);
    });
  });

  group('evaluateUpdate — matrix', () {
    // T01: master switch wins even with force flag set.
    test('T01 disabled master releases gate even when force is true', () {
      final d = decide(
        policy(master: false, min: 18, latest: 18, force: true),
        playStatus: play(),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.policyDisabled);
    });

    test('expired policy never enforces', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true),
        expired: true,
        playStatus: play(),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.policyExpired);
    });

    // T03: exact boundary — at minimum and latest means current.
    test('T03 installed exactly at latest is current', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true, optional: true),
        installed: 18,
        playStatus: play(offered: 18),
      );
      expect(d.action, UpdateAction.none);
    });

    // T04: never downgrade.
    test('T04 installed newer than offered never prompts', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true, optional: true),
        installed: 19,
        playStatus: play(offered: 18),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.alreadyCurrent);
    });

    // T05: optional only when below latest but at/above minimum.
    test('T05 below latest yields optional prompt', () {
      final d = decide(
        policy(min: 17, latest: 18, optional: true),
        installed: 17,
        playStatus: play(offered: 18),
      );
      expect(d.action, UpdateAction.optional);
      expect(d.offeredBuild, 18);
    });

    // T06: mandatory when below minimum and offer satisfies it.
    test('T06 below minimum with sufficient offer is required', () {
      final d = decide(
        policy(min: 17, latest: 18, force: true, optional: true),
        installed: 16,
        playStatus: play(offered: 17),
      );
      expect(d.action, UpdateAction.required);
      expect(d.reason, UpdateReason.belowMinimumRequired);
      expect(d.offeredBuild, 17);
    });

    // T07: offer below the minimum must not hard-block.
    test('T07 insufficient offer never blocks', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true),
        installed: 16,
        playStatus: play(offered: 17),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.offerInsufficient);
    });

    // T08: force off means optional even below minimum.
    test('T08 below minimum with force off stays optional', () {
      final d = decide(
        policy(min: 18, latest: 18, force: false, optional: true),
        installed: 17,
        playStatus: play(offered: 18),
      );
      expect(d.action, UpdateAction.optional);
    });

    // T09: no Play offer / not eligible — never hard-block.
    test('T09 without a Play offer nothing is enforced', () {
      for (final s in [
        play(eligible: false),
        play(available: false, offered: null),
        play(offered: null),
      ]) {
        final d = decide(
          policy(min: 18, latest: 18, force: true, optional: true),
          playStatus: s,
        );
        expect(d.action, UpdateAction.none, reason: 'status $s');
      }
    });

    // T10: immediate flow disallowed — no hard block, but plan rule 4.1.5
    // degradation offers the non-blocking store path since a sufficient
    // update exists.
    test('T10 immediate disallowed degrades to non-blocking store offer', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true),
        installed: 16,
        playStatus: play(immediate: false),
      );
      expect(d.action, UpdateAction.optional);
      expect(d.reason, UpdateReason.immediateFlowUnavailable);
      expect(d.offeredBuild, 18);
    });

    test('immediate-disallowed degradation works even with optional off', () {
      // It is the mandatory path degrading, not a recommendation — the
      // optional switch does not govern it.
      final d = decide(
        policy(min: 18, latest: 18, force: true, optional: false),
        installed: 16,
        playStatus: play(immediate: false),
      );
      expect(d.action, UpdateAction.optional);
      expect(d.reason, UpdateReason.immediateFlowUnavailable);
    });

    test('immediate disallowed with insufficient offer stays fully off', () {
      // Never present a build below the minimum as the solution.
      final d = decide(
        policy(min: 19, latest: 19, force: true),
        installed: 16,
        playStatus: play(immediate: false, offered: 18),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.offerInsufficient);
    });

    test('in-progress immediate update always resumes', () {
      final d = decide(
        policy(min: 18, latest: 18),
        installed: 18,
        playStatus: play(inProgress: true, offered: 18),
      );
      expect(d.action, UpdateAction.required);
      expect(d.reason, UpdateReason.inProgressResume);
    });

    test('sideloaded distribution is never hard-blocked', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true),
        installed: 1,
        distribution: false,
        playStatus: play(),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.distributionUnsupported);
    });

    test('unreadable installed build never blocks', () {
      final d = decide(
        policy(min: 18, latest: 18, force: true),
        installed: null,
        playStatus: play(),
      );
      expect(d.action, UpdateAction.none);
      expect(d.reason, UpdateReason.installedBuildUnreadable);
    });

    test(
      'in-progress resume beats disabled-enforcement order only after expiry checks',
      () {
        // Expired policy must win even over a resume — the user was told the
        // requirement is gone.
        final d = decide(
          policy(min: 18, latest: 18, force: true),
          expired: true,
          playStatus: play(inProgress: true),
        );
        expect(d.action, UpdateAction.none);
      },
    );

    test('optional not prompted when offer below latest even though newer', () {
      // Offer 17 > installed 16 but latest is 18 — a partial upgrade is not
      // the recommended target.
      final d = decide(
        policy(min: 0, latest: 18, optional: true),
        installed: 16,
        playStatus: play(offered: 17),
      );
      expect(d.action, UpdateAction.none);
    });
  });
}

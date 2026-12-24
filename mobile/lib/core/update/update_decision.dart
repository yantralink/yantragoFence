/// Pure update decision engine — evaluates the validated policy, the
/// installed build and what Google Play actually offers this device.
///
/// Per the plan section 4: we never hard-block a user who cannot install a
/// sufficient update, never request a downgrade, and never trust a build
/// number alone to prove Play eligibility.
library;

import 'update_config.dart';

/// The outcome of one evaluation.
enum UpdateAction {
  /// Nothing to do — app continues normally.
  none,

  /// Dismissible "update available" prompt.
  optional,

  /// Blocking "update required" gate.
  required,
}

/// Machine-readable reason for the decision — drives tests and diagnostics.
enum UpdateReason {
  policyDisabled,
  policyInvalid,
  policyExpired,
  distributionUnsupported,
  installedBuildUnreadable,
  alreadyCurrent,
  noPlayOffer,
  offerInsufficient,
  immediateFlowUnavailable,
  belowLatestOptional,
  belowMinimumRequired,
  inProgressResume,
}

class UpdateDecision {
  final UpdateAction action;
  final UpdateReason reason;

  /// The version code Play offers, when an update is available. Never set
  /// when Play reports nothing.
  final int? offeredBuild;

  const UpdateDecision(this.action, this.reason, {this.offeredBuild});

  const UpdateDecision.none(UpdateReason reason)
    : this(UpdateAction.none, reason);
}

/// What the Play client reports for this device/account. Immutable snapshot
/// so a decision is never made against half-fresh state.
class PlayUpdateStatus {
  /// True when the device/account can receive Play updates at all (Play
  /// Store present, app owned, compatible). False when sideloaded, Play
  /// missing, or ownership unconfirmed.
  final bool playEligible;

  /// Update availability state mapped from the Play API.
  final bool updateAvailable;

  /// Offered version code — meaningful only when [updateAvailable].
  final int? offeredBuild;

  /// Whether Play permits the immediate (blocking) flow now.
  final bool immediateAllowed;

  /// Whether Play permits the flexible (background) flow now.
  final bool flexibleAllowed;

  /// An immediate update the user started is incomplete — must be resumed.
  final bool immediateInProgress;

  /// A flexible update finished downloading and waits for installation —
  /// independent of any policy, since the user already committed to it.
  final bool flexibleDownloaded;

  const PlayUpdateStatus({
    required this.playEligible,
    this.updateAvailable = false,
    this.offeredBuild,
    this.immediateAllowed = false,
    this.flexibleAllowed = false,
    this.immediateInProgress = false,
    this.flexibleDownloaded = false,
  });

  /// No usable Play information — treat as "cannot enforce".
  static const PlayUpdateStatus unavailable = PlayUpdateStatus(
    playEligible: false,
  );
}

/// Evaluates one consistent snapshot. Pure: no I/O, no clock, no randomness.
///
/// [policy] must already be validated. [policyExpired] is computed by the
/// caller against its freshness window. When Play information could not be
/// fetched at all, pass [PlayUpdateStatus.unavailable] — the engine then
/// refuses enforcement.
UpdateDecision evaluateUpdate({
  required UpdatePolicy policy,
  required bool policyExpired,
  required int? installedBuild,
  required bool playDistribution,
  required PlayUpdateStatus play,
}) {
  // 1. Master switch / expiry win over everything — releases obsolete gates.
  if (policy.isEffectivelyDisabled) {
    return const UpdateDecision.none(UpdateReason.policyDisabled);
  }
  if (policyExpired) {
    return const UpdateDecision.none(UpdateReason.policyExpired);
  }

  // 2. An in-progress immediate update always resumes regardless of where
  // the thresholds sit — the user committed to installing it.
  if (play.immediateInProgress) {
    return UpdateDecision(
      UpdateAction.required,
      UpdateReason.inProgressResume,
      offeredBuild: play.offeredBuild,
    );
  }

  // 3. Unsupported distribution — sideloaded APKs and unknown sources never
  // get hard-blocked; their build numbers follow no shared sequence.
  if (!playDistribution) {
    return const UpdateDecision.none(UpdateReason.distributionUnsupported);
  }

  // 4. Without a reliable installed build there is nothing safe to compare.
  if (installedBuild == null) {
    return const UpdateDecision.none(UpdateReason.installedBuildUnreadable);
  }

  // 5. Nothing enforceable without an actual Play offer — never send the
  // user to a store page that only shows Open.
  if (!play.playEligible ||
      !play.updateAvailable ||
      play.offeredBuild == null) {
    return const UpdateDecision.none(UpdateReason.noPlayOffer);
  }
  final offered = play.offeredBuild!;

  // 6. Play offers nothing newer — including the downgrade case.
  if (offered <= installedBuild) {
    return const UpdateDecision.none(UpdateReason.alreadyCurrent);
  }

  // 7. Mandatory path: below minimum AND force on AND the offer actually
  // satisfies the minimum AND immediate flow is permitted.
  if (policy.forceEnabled &&
      policy.minBuild > 0 &&
      installedBuild < policy.minBuild) {
    if (offered < policy.minBuild) {
      return const UpdateDecision.none(UpdateReason.offerInsufficient);
    }
    if (!play.immediateAllowed) {
      // Plan rule 4.1.5 degradation: a sufficient update exists but the
      // blocking flow is denied — never block, but do offer the
      // non-blocking store path. This is independent of the optional
      // switch because it is the mandatory path degrading, not a
      // recommendation. The UI routes this reason to the store listing
      // rather than the flexible flow.
      return UpdateDecision(
        UpdateAction.optional,
        UpdateReason.immediateFlowUnavailable,
        offeredBuild: offered,
      );
    }
    return UpdateDecision(
      UpdateAction.required,
      UpdateReason.belowMinimumRequired,
      offeredBuild: offered,
    );
  }

  // 8. Optional path: below latest AND optional on AND offer reaches latest.
  if (policy.optionalEnabled &&
      policy.latestBuild > 0 &&
      installedBuild < policy.latestBuild &&
      offered >= policy.latestBuild) {
    return UpdateDecision(
      UpdateAction.optional,
      UpdateReason.belowLatestOptional,
      offeredBuild: offered,
    );
  }

  return const UpdateDecision.none(UpdateReason.alreadyCurrent);
}

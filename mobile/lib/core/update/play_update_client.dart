/// Abstraction over the Google Play in-app update API.
///
/// The real adapter (Phase 3) wraps the Play core library; tests substitute
/// fakes. Everything returns snapshots — the decision engine never sees
/// half-fresh mutable state.
library;

import 'update_decision.dart';

/// Result of attempting to launch an update flow.
enum UpdateFlowResult {
  /// User accepted; installation is underway (or completed for immediate).
  accepted,

  /// User dismissed or backed out — NOT an error. The mandatory gate must
  /// reappear if still valid.
  cancelled,

  /// The flow could not start (storage, Play error, no connectivity…).
  failedToLaunch,

  /// Installation itself failed after acceptance.
  installFailed,
}

abstract class PlayUpdateClient {
  /// Fresh snapshot of what Play can offer this device/account. Must never
  /// throw — failures degrade to [PlayUpdateStatus.unavailable] so the
  /// engine refuses enforcement rather than guessing.
  Future<PlayUpdateStatus> checkAvailability();

  /// Start the immediate (blocking) flow. Throws nothing; outcomes are
  /// reported through [UpdateFlowResult].
  Future<UpdateFlowResult> startImmediate();

  /// Start the flexible (background) flow.
  Future<UpdateFlowResult> startFlexible();

  /// Complete a downloaded flexible update — typically restarts the app.
  Future<void> completeFlexibleInstall();

  /// Open the app's Play Store page as a fallback. Returns false when no
  /// store or browser could be opened.
  Future<bool> openStoreListing();
}

/// Whether this installation came through Google Play with the production
/// signing lineage. Sideloaded/debug installs return false and are never
/// hard-blocked (their build numbers share no sequence with Play).
abstract class InstallSource {
  bool get isPlayDistribution;
}

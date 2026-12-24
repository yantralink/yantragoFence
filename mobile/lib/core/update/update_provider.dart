/// Riverpod wiring for the update gate — single active check, coalesced
/// triggers, dismissal-aware optional prompts, expiry scheduling.
///
/// The controller never gates on an error: any failure degrades to the
/// previous state or to "none", never the other way around.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'play_update_client.dart';
import 'update_decision.dart';
import 'update_dismissal_store.dart';
import 'update_service.dart';

/// What the UI layer needs to render.
class UpdateGateState {
  /// Null while the first check has not completed — UI must not gate on it.
  final UpdateDecision? decision;

  /// A check is in flight; duplicate triggers are coalesced.
  final bool checking;

  /// The current optional prompt is within its dismissal reminder window —
  /// the UI must not show it again yet. Mandatory decisions ignore this.
  final bool optionalSuppressed;

  /// True after a launch attempt failed so the gate can surface the failure
  /// copy instead of a silent no-op.
  final bool launchFailed;

  /// A flexible update finished downloading and waits for a restart to
  /// install. Policy-independent: the user already committed to this
  /// update, so even a dead policy must not strand it.
  final bool flexibleReadyToInstall;

  const UpdateGateState({
    this.decision,
    this.checking = false,
    this.optionalSuppressed = false,
    this.launchFailed = false,
    this.flexibleReadyToInstall = false,
  });

  /// True when the mandatory gate must cover the app.
  bool get isRequiredActive => decision?.action == UpdateAction.required;

  /// True when the optional dialog may be presented.
  bool get isOptionalPresentable =>
      decision?.action == UpdateAction.optional && !optionalSuppressed;

  UpdateGateState copyWith({
    UpdateDecision? decision,
    bool? checking,
    bool? optionalSuppressed,
    bool? launchFailed,
    bool? flexibleReadyToInstall,
  }) => UpdateGateState(
    decision: decision ?? this.decision,
    checking: checking ?? this.checking,
    optionalSuppressed: optionalSuppressed ?? this.optionalSuppressed,
    launchFailed: launchFailed ?? this.launchFailed,
    flexibleReadyToInstall:
        flexibleReadyToInstall ?? this.flexibleReadyToInstall,
  );
}

class UpdateGateController extends StateNotifier<UpdateGateState> {
  final UpdateService service;
  final PlayUpdateClient playClient;
  final InstallSource installSource;
  final UpdateDismissalStore dismissalStore;
  final DateTime Function() clock;

  UpdateGateController({
    required this.service,
    required this.playClient,
    required this.installSource,
    UpdateDismissalStore? dismissalStore,
    DateTime Function()? clock,
  }) : dismissalStore = dismissalStore ?? MemoryUpdateDismissalStore(),
       clock = clock ?? DateTime.now,
       super(const UpdateGateState());

  UpdateSnapshot? _lastSnapshot;
  Timer? _expiryTimer;

  /// True once a flexible download was accepted in this process. While set,
  /// checks never skip the Play round-trip — the downloaded-install state
  /// must be tracked even if the policy dies mid-download.
  bool _flexibleInFlight = false;

  /// Runs one evaluation. Safe to call from cold start, resume, realtime
  /// events and manual retry — concurrent invocations collapse into the
  /// in-flight one.
  Future<void> check() async {
    if (state.checking) return;
    state = state.copyWith(checking: true, launchFailed: false);
    try {
      final snapshot = await service.loadSnapshot();
      // Skip the Play round-trip when the policy cannot enforce anything —
      // per the plan, no unnecessary Play requests. The engine checks the
      // disabled/expired reasons before anything Play-related, so the
      // verdict is identical; only the cost differs. (Master-off never
      // resumes in-progress flows — the documented Phase 1 decision — so
      // no information is lost.) Exception: a flexible download committed
      // in this process keeps its eligibility tracking alive.
      final skipPlay =
          (snapshot.policy.isEffectivelyDisabled || snapshot.policyExpired) &&
          !_flexibleInFlight;
      final play = skipPlay
          ? PlayUpdateStatus.unavailable
          : await playClient.checkAvailability();
      final decision = decide(
        snapshot,
        playDistribution: installSource.isPlayDistribution,
        play: play,
      );
      _lastSnapshot = snapshot;
      final suppressed = await _computeSuppression(decision);
      state = state.copyWith(
        decision: decision,
        checking: false,
        optionalSuppressed: suppressed,
        flexibleReadyToInstall: play.flexibleDownloaded,
      );
      _scheduleExpiry(snapshot, decision);
    } catch (_) {
      // Fail open — never let a check error become a gate.
      state = state.copyWith(checking: false);
    }
  }

  Future<bool> _computeSuppression(UpdateDecision decision) async {
    if (decision.action != UpdateAction.optional) return false;
    try {
      final record = await dismissalStore.read();
      final hours = _lastSnapshot?.policy.reminderHours ?? 24;
      return isOptionalSuppressed(
        decision: decision,
        record: record,
        reminderHours: hours,
        now: clock(),
      );
    } catch (_) {
      return false;
    }
  }

  /// While a mandatory gate is up, the policy must release itself the
  /// moment it ages out — even if the user never touches the screen.
  /// Re-checking re-reads freshness; a failed refetch still releases.
  void _scheduleExpiry(UpdateSnapshot snapshot, UpdateDecision decision) {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (decision.action != UpdateAction.required) return;
    final expiresAt = snapshot.policyExpiresAt;
    if (expiresAt == null) return;
    final remaining = expiresAt.difference(clock());
    if (remaining.isNegative) return;
    _expiryTimer = Timer(remaining, () {
      unawaited(check());
    });
  }

  /// Records dismissal of the optional prompt — any form of dismissal
  /// (Later, tap-outside, Back) counts, per the plan's cooldown rule.
  Future<void> dismissOptional() async {
    final offered = state.decision?.offeredBuild;
    if (offered == null) return;
    final record = DismissalRecord(offeredBuild: offered, dismissedAt: clock());
    await dismissalStore.write(record);
    if (state.decision?.action == UpdateAction.optional) {
      state = state.copyWith(optionalSuppressed: true);
    }
  }

  /// Starts the blocking update flow. Cancellation is not an error — the
  /// gate stays. Failures are surfaced so the UI can show failure copy.
  Future<void> launchImmediateUpdate() async {
    final result = await playClient.startImmediate();
    switch (result) {
      case UpdateFlowResult.accepted:
      case UpdateFlowResult.cancelled:
        // Accepted: Play owns the screen now. Cancelled: re-evaluate so an
        // expired/rolled-back policy releases the gate instead of trapping.
        unawaited(check());
      case UpdateFlowResult.failedToLaunch:
      case UpdateFlowResult.installFailed:
        state = state.copyWith(launchFailed: true);
    }
  }

  /// Starts the update path for optional prompts. Two distinct paths share
  /// this entry point: a normal recommendation uses the background
  /// (flexible) flow, while the degraded-mandatory case (immediate flow
  /// denied by Play) goes straight to the store listing — the only
  /// non-blocking path the plan allows there.
  Future<void> launchOptionalUpdate() async {
    if (state.decision?.reason == UpdateReason.immediateFlowUnavailable) {
      final opened = await playClient.openStoreListing();
      if (!opened) {
        state = state.copyWith(launchFailed: true);
      }
      return;
    }
    final result = await playClient.startFlexible();
    switch (result) {
      case UpdateFlowResult.accepted:
        _flexibleInFlight = true;
        // The plugin's flexible future resolves when the download finishes
        // (its success fires on InstallStatus.DOWNLOADED) — so acceptance
        // here means the update is ready to install, not merely started.
        state = state.copyWith(flexibleReadyToInstall: true);
      case UpdateFlowResult.cancelled:
        // Not an error — no state change.
        break;
      case UpdateFlowResult.failedToLaunch:
      case UpdateFlowResult.installFailed:
        state = state.copyWith(launchFailed: true);
    }
  }

  /// Installs a downloaded flexible update — typically restarts the app.
  Future<void> completeFlexibleInstall() =>
      playClient.completeFlexibleInstall();

  /// Store fallback when the in-app flow cannot start.
  Future<bool> openStoreListing() => playClient.openStoreListing();

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }
}

/// Update service — assembles one consistent snapshot per evaluation:
/// validated policy (with freshness), installed build and Play status.
///
/// Failure philosophy per the plan: fail open. Any fetch/parse/timeout
/// problem degrades to a decision that never blocks. Freshness is measured
/// from the last *verified successful* fetch — cached reads don't extend it.
library;

import 'package:firebase_remote_config/firebase_remote_config.dart';

import 'update_config.dart';
import 'update_decision.dart';

/// Keys — must match the Firebase console template exactly.
class UpdateRemoteKeys {
  UpdateRemoteKeys._();
  static const masterEnabled = 'android_update_enabled';
  static const minBuild = 'android_min_build';
  static const latestBuild = 'android_latest_build';
  static const forceEnabled = 'android_force_update_enabled';
  static const optionalEnabled = 'android_optional_update_enabled';
  static const reminderHours = 'android_reminder_hours';
}

/// How long a successfully fetched policy may drive enforcement.
const Duration kPolicyMaxAge = Duration(hours: 1);

/// One evaluation input bundle.
class UpdateSnapshot {
  final UpdatePolicy policy;
  final bool policyExpired;
  final int? installedBuild;
  final String versionName;

  /// When the current policy stops being enforceable, if a verified fetch
  /// exists. Null when nothing enforceable is on the clock — callers must
  /// not schedule expiry work then.
  final DateTime? policyExpiresAt;

  const UpdateSnapshot({
    required this.policy,
    required this.policyExpired,
    required this.installedBuild,
    required this.versionName,
    this.policyExpiresAt,
  });
}

/// Abstraction over the Firebase singleton for tests.
abstract class RemoteConfigSource {
  Future<void> ensureInitialized();
  Future<void> fetchAndActivate();
  bool getBool(String key);
  double getNumber(String key);

  /// Null when nothing has ever been fetched successfully.
  DateTime? get lastFetchTime;

  /// Distinguishes "fetch succeeded, values unchanged" from failure — the
  /// plan requires freshness to be based on verified success only.
  RemoteConfigFetchStatus get lastFetchStatus;

  /// Realtime config-update events (used to detect a policy rollback while
  /// the mandatory gate is up).
  Stream<void> get configUpdates;
}

/// Production adapter over the Firebase singleton.
class FirebaseRemoteConfigSource implements RemoteConfigSource {
  final FirebaseRemoteConfig _rc;
  FirebaseRemoteConfigSource(this._rc);

  @override
  Future<void> ensureInitialized() async {
    await _rc.setConfigSettings(
      RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 5),
        minimumFetchInterval: const Duration(hours: 1),
      ),
    );
    // In-app defaults mirror UpdatePolicy.disabled — a fresh install with no
    // network never enforces anything.
    await _rc.setDefaults(const {
      UpdateRemoteKeys.masterEnabled: false,
      UpdateRemoteKeys.minBuild: 0,
      UpdateRemoteKeys.latestBuild: 0,
      UpdateRemoteKeys.forceEnabled: false,
      UpdateRemoteKeys.optionalEnabled: false,
      UpdateRemoteKeys.reminderHours: 24,
    });
  }

  @override
  Future<void> fetchAndActivate() => _rc.fetchAndActivate();

  @override
  bool getBool(String key) => _rc.getBool(key);

  @override
  double getNumber(String key) => _rc.getDouble(key);

  @override
  DateTime? get lastFetchTime =>
      _rc.lastFetchTime.millisecondsSinceEpoch == 0 ? null : _rc.lastFetchTime;

  @override
  RemoteConfigFetchStatus get lastFetchStatus => _rc.lastFetchStatus;

  @override
  Stream<void> get configUpdates => _rc.onConfigUpdated.map((_) {});
}

/// No-op source used when Firebase is unavailable (not initialized, tests,
/// unsupported platforms). Everything reads as "never fetched" — the
/// resulting snapshot is expired and enforces nothing.
class DisabledRemoteConfigSource implements RemoteConfigSource {
  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> fetchAndActivate() async {}

  @override
  bool getBool(String key) => false;

  @override
  double getNumber(String key) => 0;

  @override
  DateTime? get lastFetchTime => null;

  @override
  RemoteConfigFetchStatus get lastFetchStatus =>
      RemoteConfigFetchStatus.noFetchYet;

  @override
  Stream<void> get configUpdates => const Stream<void>.empty();
}

/// Reads the installed package — abstracted so tests avoid platform channels.
abstract class InstalledPackage {
  int? get buildNumber;
  String get versionName;
}

class UpdateService {
  final RemoteConfigSource remoteConfig;
  final InstalledPackage installedPackage;
  final DateTime Function() clock;
  final Duration policyMaxAge;

  UpdateService({
    required this.remoteConfig,
    required this.installedPackage,
    required this.clock,
    this.policyMaxAge = kPolicyMaxAge,
  });

  /// Fetches (throttled by Firebase settings) and assembles the snapshot.
  ///
  /// Never throws. A failed fetch leaves whatever was previously activated
  /// in place; freshness decides whether it may still enforce.
  Future<UpdateSnapshot> loadSnapshot() async {
    try {
      await remoteConfig.ensureInitialized();
      await remoteConfig.fetchAndActivate();
    } catch (_) {
      // Fail open — stale/local state is evaluated with expiry rules.
    }
    final policy =
        UpdatePolicy.tryParse(
          masterEnabled: _safeBool(UpdateRemoteKeys.masterEnabled),
          minBuild: _safeNum(UpdateRemoteKeys.minBuild),
          latestBuild: _safeNum(UpdateRemoteKeys.latestBuild),
          forceEnabled: _safeBool(UpdateRemoteKeys.forceEnabled),
          optionalEnabled: _safeBool(UpdateRemoteKeys.optionalEnabled),
          reminderHours: _safeNum(UpdateRemoteKeys.reminderHours),
        ) ??
        UpdatePolicy.disabled;

    final fetchedAt = remoteConfig.lastFetchTime;
    final fetchSucceeded =
        remoteConfig.lastFetchStatus == RemoteConfigFetchStatus.success;
    final expired =
        !fetchSucceeded ||
        fetchedAt == null ||
        clock().difference(fetchedAt) >= policyMaxAge ||
        fetchedAt.isAfter(clock().add(const Duration(minutes: 5)));

    return UpdateSnapshot(
      policy: policy,
      policyExpired: expired,
      installedBuild: installedPackage.buildNumber,
      versionName: installedPackage.versionName,
      policyExpiresAt: fetchSucceeded && fetchedAt != null && !expired
          ? fetchedAt.add(policyMaxAge)
          : null,
    );
  }

  Object? _safeBool(String key) {
    try {
      return remoteConfig.getBool(key);
    } catch (_) {
      return null;
    }
  }

  Object? _safeNum(String key) {
    try {
      return remoteConfig.getNumber(key);
    } catch (_) {
      return null;
    }
  }
}

/// Convenience: evaluate a snapshot against a Play status in one call.
UpdateDecision decide(
  UpdateSnapshot snapshot, {
  required bool playDistribution,
  required PlayUpdateStatus play,
}) {
  return evaluateUpdate(
    policy: snapshot.policy,
    policyExpired: snapshot.policyExpired,
    installedBuild: snapshot.installedBuild,
    playDistribution: playDistribution,
    play: play,
  );
}

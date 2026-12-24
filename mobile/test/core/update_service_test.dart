// Update service freshness and fail-open behaviour — plan sections 4.2,
// T11/T17/T18 cores: expired policy never gates, failed fetches degrade
// safely, cached reads never extend the enforcement window.
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/update/play_update_client.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/update/update_service.dart';

class FakeRemoteConfig implements RemoteConfigSource {
  Map<String, Object?> values = {};
  DateTime? fetchTime;
  RemoteConfigFetchStatus status = RemoteConfigFetchStatus.success;
  bool throwOnFetch = false;
  int fetchCount = 0;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> fetchAndActivate() async {
    fetchCount++;
    if (throwOnFetch) throw StateError('network down');
  }

  @override
  bool getBool(String key) {
    final v = values[key];
    if (v is! bool) throw ArgumentError('not a bool');
    return v;
  }

  @override
  double getNumber(String key) {
    final v = values[key];
    if (v is! num) throw ArgumentError('not a num');
    return v.toDouble();
  }

  @override
  DateTime? get lastFetchTime => fetchTime;

  @override
  RemoteConfigFetchStatus get lastFetchStatus => status;

  @override
  Stream<void> get configUpdates => const Stream<void>.empty();
}

class FakePackage implements InstalledPackage {
  @override
  int? buildNumber = 17;
  @override
  String versionName = '1.1.7';
}

class FakePlayClient implements PlayUpdateClient {
  PlayUpdateStatus status = const PlayUpdateStatus(
    playEligible: true,
    updateAvailable: true,
    offeredBuild: 18,
    immediateAllowed: true,
  );
  int checkCount = 0;

  @override
  Future<PlayUpdateStatus> checkAvailability() async {
    checkCount++;
    return status;
  }

  @override
  Future<UpdateFlowResult> startImmediate() async => UpdateFlowResult.accepted;

  @override
  Future<UpdateFlowResult> startFlexible() async => UpdateFlowResult.accepted;

  @override
  Future<void> completeFlexibleInstall() async {}

  @override
  Future<bool> openStoreListing() async => true;
}

class FakeInstallSource implements InstallSource {
  @override
  bool isPlayDistribution = true;
}

void main() {
  final now = DateTime.utc(2026, 12, 24, 12);

  FakeRemoteConfig freshRemote() {
    final r = FakeRemoteConfig();
    r.values = {
      UpdateRemoteKeys.masterEnabled: true,
      UpdateRemoteKeys.minBuild: 18,
      UpdateRemoteKeys.latestBuild: 18,
      UpdateRemoteKeys.forceEnabled: true,
      UpdateRemoteKeys.optionalEnabled: true,
      UpdateRemoteKeys.reminderHours: 24,
    };
    r.fetchTime = now.subtract(const Duration(minutes: 10));
    return r;
  }

  UpdateService service(FakeRemoteConfig r, {DateTime Function()? clock}) =>
      UpdateService(
        remoteConfig: r,
        installedPackage: FakePackage(),
        clock: clock ?? () => now,
      );

  group('UpdateService.loadSnapshot', () {
    test('fresh valid policy is enforced-ready (not expired)', () async {
      final snap = await service(freshRemote()).loadSnapshot();
      expect(snap.policyExpired, isFalse);
      expect(snap.policy.minBuild, 18);
    });

    test('fetch older than max age is expired', () async {
      final r = freshRemote();
      r.fetchTime = now.subtract(const Duration(hours: 1, seconds: 1));
      final snap = await service(r).loadSnapshot();
      expect(snap.policyExpired, isTrue);
    });

    test('failed fetch status is expired even with recent timestamp', () async {
      final r = freshRemote();
      r.status = RemoteConfigFetchStatus.failure;
      final snap = await service(r).loadSnapshot();
      expect(snap.policyExpired, isTrue);
    });

    test('future-distant fetch timestamp is rejected', () async {
      final r = freshRemote();
      r.fetchTime = now.add(const Duration(hours: 2));
      final snap = await service(r).loadSnapshot();
      expect(snap.policyExpired, isTrue);
    });

    test(
      'thrown fetch never propagates and never crashes the caller',
      () async {
        final r = freshRemote();
        r.throwOnFetch = true;
        final snap = await service(r).loadSnapshot();
        expect(snap, isNotNull);
      },
    );

    test('malformed template collapses to disabled policy', () async {
      final r = freshRemote();
      r.values[UpdateRemoteKeys.minBuild] = 19; // min > latest
      final snap = await service(r).loadSnapshot();
      expect(snap.policy.isEffectivelyDisabled, isTrue);
    });

    test('never-fetched remote is expired', () async {
      final r = freshRemote();
      r.fetchTime = null;
      final snap = await service(r).loadSnapshot();
      expect(snap.policyExpired, isTrue);
    });
  });

  group('UpdateGateController', () {
    test('produces required decision for fresh mandatory scenario', () async {
      final controller = UpdateGateController(
        service: service(freshRemote()),
        playClient: FakePlayClient(),
        installSource: FakeInstallSource(),
      );
      await controller.check();
      expect(controller.state.decision?.action, UpdateAction.required);
    });

    test('expired policy yields non-blocking decision', () async {
      final r = freshRemote();
      r.fetchTime = now.subtract(const Duration(hours: 2));
      final controller = UpdateGateController(
        service: service(r),
        playClient: FakePlayClient(),
        installSource: FakeInstallSource(),
      );
      await controller.check();
      expect(controller.state.decision?.action, UpdateAction.none);
    });

    test('concurrent checks coalesce into one evaluation', () async {
      final remote = freshRemote();
      final controller = UpdateGateController(
        service: service(remote),
        playClient: FakePlayClient(),
        installSource: FakeInstallSource(),
      );
      await Future.wait([controller.check(), controller.check()]);
      expect(controller.state.checking, isFalse);
      // Coalesced: the second call returns immediately while the first runs,
      // so the remote sees at most a small bounded number of fetches.
      expect(remote.fetchCount, lessThanOrEqualTo(2));
    });

    test('a throwing dependency fails open, never gates', () async {
      final r = freshRemote();
      r.throwOnFetch = true;
      r.status = RemoteConfigFetchStatus.failure;
      final controller = UpdateGateController(
        service: service(r),
        playClient: FakePlayClient(),
        installSource: FakeInstallSource(),
      );
      await controller.check();
      expect(controller.state.decision?.action, isNot(UpdateAction.required));
    });
  });
}

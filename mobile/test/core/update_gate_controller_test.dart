// Phase 2 controller behaviour — dismissal suppression, launch failure
// surfacing, expiry-driven release. Plan sections 6 and 4.2: dismissal
// never suppresses mandatory updates, a newer offer prompts sooner, and
// an aged-out policy releases the gate by itself.
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/update/play_update_client.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_dismissal_store.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/update/update_service.dart';

class FakeRemoteConfig implements RemoteConfigSource {
  Map<String, Object?> values = {};
  DateTime? fetchTime;
  RemoteConfigFetchStatus status = RemoteConfigFetchStatus.success;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> fetchAndActivate() async {}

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
    offeredBuild: 20,
    immediateAllowed: true,
    flexibleAllowed: true,
  );
  UpdateFlowResult immediateResult = UpdateFlowResult.accepted;
  UpdateFlowResult flexibleResult = UpdateFlowResult.accepted;
  int availabilityChecks = 0;

  @override
  Future<PlayUpdateStatus> checkAvailability() async {
    availabilityChecks++;
    return status;
  }

  @override
  Future<UpdateFlowResult> startImmediate() async => immediateResult;

  @override
  Future<UpdateFlowResult> startFlexible() async => flexibleResult;

  @override
  Future<void> completeFlexibleInstall() async {}

  bool storeOpened = false;
  bool storeResult = true;

  @override
  Future<bool> openStoreListing() async {
    storeOpened = true;
    return storeResult;
  }
}

class FakeInstallSource implements InstallSource {
  @override
  bool isPlayDistribution = true;
}

void main() {
  final now = DateTime.utc(2026, 12, 24, 12);

  FakeRemoteConfig optionalRemote({int latest = 20}) {
    final r = FakeRemoteConfig();
    r.values = {
      UpdateRemoteKeys.masterEnabled: true,
      UpdateRemoteKeys.minBuild: 0,
      UpdateRemoteKeys.latestBuild: latest,
      UpdateRemoteKeys.forceEnabled: false,
      UpdateRemoteKeys.optionalEnabled: true,
      UpdateRemoteKeys.reminderHours: 24,
    };
    r.fetchTime = now.subtract(const Duration(minutes: 5));
    return r;
  }

  FakeRemoteConfig mandatoryRemote() {
    final r = FakeRemoteConfig();
    r.values = {
      UpdateRemoteKeys.masterEnabled: true,
      UpdateRemoteKeys.minBuild: 20,
      UpdateRemoteKeys.latestBuild: 20,
      UpdateRemoteKeys.forceEnabled: true,
      UpdateRemoteKeys.optionalEnabled: true,
      UpdateRemoteKeys.reminderHours: 24,
    };
    r.fetchTime = now.subtract(const Duration(minutes: 5));
    return r;
  }

  UpdateGateController controller(
    FakeRemoteConfig remote, {
    FakePlayClient? play,
    UpdateDismissalStore? store,
    DateTime Function()? clock,
  }) {
    return UpdateGateController(
      service: UpdateService(
        remoteConfig: remote,
        installedPackage: FakePackage(),
        clock: clock ?? () => now,
      ),
      playClient: play ?? FakePlayClient(),
      installSource: FakeInstallSource(),
      dismissalStore: store ?? MemoryUpdateDismissalStore(),
      clock: clock ?? () => now,
    );
  }

  group('optional suppression', () {
    test('fresh optional decision is presentable', () async {
      final c = controller(optionalRemote());
      await c.check();
      expect(c.state.decision?.action, UpdateAction.optional);
      expect(c.state.isOptionalPresentable, isTrue);
    });

    test('dismissal suppresses the same offer within the window', () async {
      final store = MemoryUpdateDismissalStore();
      final c = controller(optionalRemote(), store: store);
      await c.check();
      await c.dismissOptional();
      expect(c.state.isOptionalPresentable, isFalse);
      expect(store.record?.offeredBuild, 20);
      // A re-check within the window stays suppressed.
      await c.check();
      expect(c.state.isOptionalPresentable, isFalse);
    });

    test('a newer offer prompts again despite a recent dismissal', () async {
      final store = MemoryUpdateDismissalStore();
      final remote = optionalRemote();
      final c = controller(remote, store: store);
      await c.check();
      await c.dismissOptional();
      // Play now offers 21 and the policy latest moved up.
      remote.values[UpdateRemoteKeys.latestBuild] = 21;
      (c.playClient as FakePlayClient).status = const PlayUpdateStatus(
        playEligible: true,
        updateAvailable: true,
        offeredBuild: 21,
        flexibleAllowed: true,
      );
      await c.check();
      expect(c.state.decision?.offeredBuild, 21);
      expect(c.state.isOptionalPresentable, isTrue);
    });

    test('an expired window re-presents the same offer', () async {
      final store = MemoryUpdateDismissalStore();
      final remote = optionalRemote();
      var time = now;
      final c = controller(remote, store: store, clock: () => time);
      await c.check();
      await c.dismissOptional();
      expect(c.state.isOptionalPresentable, isFalse);
      time = now.add(const Duration(hours: 25));
      // Successful refetches over those 25 hours keep the policy itself
      // fresh — the reminder window outliving one fetch interval is the
      // normal online case.
      remote.fetchTime = time;
      await c.check();
      expect(c.state.isOptionalPresentable, isTrue);
    });

    test('dismissal never suppresses a mandatory decision', () async {
      final store = MemoryUpdateDismissalStore()
        ..record = DismissalRecord(offeredBuild: 20, dismissedAt: now);
      final c = controller(mandatoryRemote(), store: store);
      await c.check();
      expect(c.state.decision?.action, UpdateAction.required);
      expect(c.state.isRequiredActive, isTrue);
    });
  });

  group('launch outcomes', () {
    test(
      'failed launch surfaces failure state without releasing the gate',
      () async {
        final play = FakePlayClient()
          ..immediateResult = UpdateFlowResult.failedToLaunch;
        final c = controller(mandatoryRemote(), play: play);
        await c.check();
        expect(c.state.isRequiredActive, isTrue);
        await c.launchImmediateUpdate();
        expect(c.state.launchFailed, isTrue);
        expect(c.state.isRequiredActive, isTrue);
      },
    );

    test('cancellation re-evaluates and keeps a still-valid gate', () async {
      final play = FakePlayClient()
        ..immediateResult = UpdateFlowResult.cancelled;
      final c = controller(mandatoryRemote(), play: play);
      await c.check();
      await c.launchImmediateUpdate();
      // Allow the re-check microtask to finish.
      await Future<void>.delayed(Duration.zero);
      expect(c.state.launchFailed, isFalse);
      expect(c.state.isRequiredActive, isTrue);
    });

    test('launch failure flag clears on the next check', () async {
      final play = FakePlayClient()
        ..immediateResult = UpdateFlowResult.failedToLaunch;
      final c = controller(mandatoryRemote(), play: play);
      await c.check();
      await c.launchImmediateUpdate();
      expect(c.state.launchFailed, isTrue);
      await c.check();
      expect(c.state.launchFailed, isFalse);
    });
  });

  group('policy release', () {
    test('master switch off releases an in-progress enforcement', () async {
      final remote = mandatoryRemote();
      final c = controller(remote);
      await c.check();
      expect(c.state.isRequiredActive, isTrue);
      // Operator rolls back: master switch off.
      remote.values[UpdateRemoteKeys.masterEnabled] = false;
      await c.check();
      expect(c.state.isRequiredActive, isFalse);
      expect(c.state.decision?.reason, UpdateReason.policyDisabled);
    });

    test('aged-out policy no longer enforces on re-check', () async {
      var time = now;
      final remote = mandatoryRemote();
      final c = controller(remote, clock: () => time);
      await c.check();
      expect(c.state.isRequiredActive, isTrue);
      // Clock moves beyond the 1-hour enforcement window without a
      // verified refetch.
      time = now.add(const Duration(hours: 1, seconds: 1));
      await c.check();
      expect(c.state.isRequiredActive, isFalse);
      expect(c.state.decision?.reason, UpdateReason.policyExpired);
    });

    test(
      'the expiry timer self-releases the gate with no user action',
      () async {
        // Real-async test (plain test(), real timers): a policy 300ms from
        // expiry must release the gate by itself even if the user never
        // touches the screen — plan 4.2 "while blocked: schedule expiry".
        final remote = mandatoryRemote();
        remote.fetchTime = DateTime.now();
        final shortLived = UpdateService(
          remoteConfig: remote,
          installedPackage: FakePackage(),
          clock: DateTime.now,
          policyMaxAge: const Duration(milliseconds: 300),
        );
        final c = UpdateGateController(
          service: shortLived,
          playClient: FakePlayClient(),
          installSource: FakeInstallSource(),
          dismissalStore: MemoryUpdateDismissalStore(),
        );
        addTearDown(c.dispose);
        await c.check();
        expect(c.state.isRequiredActive, isTrue);
        // No interaction at all — the timer fires, re-evaluates against the
        // now-expired policy and releases.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(c.state.isRequiredActive, isFalse);
        expect(c.state.decision?.reason, UpdateReason.policyExpired);
      },
    );
  });

  group('store corruption resilience', () {
    test('unreadable store never suppresses and never crashes', () async {
      final c = controller(optionalRemote(), store: _ThrowingStore());
      await c.check();
      expect(c.state.isOptionalPresentable, isTrue);
    });
  });

  group('unnecessary Play requests', () {
    test('disabled policy never consults Play', () async {
      final remote = mandatoryRemote();
      remote.values[UpdateRemoteKeys.masterEnabled] = false;
      final play = FakePlayClient();
      final c = controller(remote, play: play);
      await c.check();
      expect(play.availabilityChecks, 0);
      expect(c.state.decision?.reason, UpdateReason.policyDisabled);
    });

    test('expired policy never consults Play', () async {
      var time = now;
      final remote = mandatoryRemote();
      final play = FakePlayClient();
      final c = controller(remote, play: play, clock: () => time);
      await c.check();
      expect(play.availabilityChecks, 1); // fresh policy did consult
      time = now.add(const Duration(hours: 2));
      await c.check();
      expect(play.availabilityChecks, 1); // expired policy does not
      expect(c.state.decision?.reason, UpdateReason.policyExpired);
    });

    test('enforcement-capable policy consults Play every check', () async {
      final play = FakePlayClient();
      final c = controller(mandatoryRemote(), play: play);
      await c.check();
      await c.check();
      expect(play.availabilityChecks, 2);
    });

    test(
      'a flexible download in flight keeps Play consultation alive',
      () async {
        final remote = optionalRemote();
        final play = FakePlayClient();
        final c = controller(remote, play: play);
        await c.check();
        // User accepts the flexible download.
        await c.launchOptionalUpdate();
        // The policy dies mid-download — Play must still be consulted so the
        // committed download is tracked to completion.
        remote.values[UpdateRemoteKeys.masterEnabled] = false;
        final before = play.availabilityChecks;
        await c.check();
        expect(play.availabilityChecks, before + 1);
      },
    );
  });

  group('flexible download completion', () {
    test('downloaded install state surfaces as ready-to-install', () async {
      final play = FakePlayClient()
        ..status = const PlayUpdateStatus(
          playEligible: true,
          updateAvailable: true,
          offeredBuild: 20,
          flexibleAllowed: true,
          flexibleDownloaded: true,
        );
      final c = controller(optionalRemote(), play: play);
      await c.check();
      expect(c.state.flexibleReadyToInstall, isTrue);
    });

    test('no download means no ready state', () async {
      final c = controller(optionalRemote());
      await c.check();
      expect(c.state.flexibleReadyToInstall, isFalse);
    });
  });

  group('optional launch routing', () {
    test('normal recommendations use the flexible flow', () async {
      final play = FakePlayClient();
      final c = controller(optionalRemote(), play: play);
      await c.check();
      expect(c.state.decision?.reason, UpdateReason.belowLatestOptional);
      await c.launchOptionalUpdate();
      expect(play.storeOpened, isFalse);
    });

    test('degraded mandatory path opens the store listing instead', () async {
      // Force applies and a sufficient offer exists, but Play denies the
      // immediate flow — the only non-blocking path is the store.
      final play = FakePlayClient()
        ..status = const PlayUpdateStatus(
          playEligible: true,
          updateAvailable: true,
          offeredBuild: 20,
          immediateAllowed: false,
        );
      final c = controller(mandatoryRemote(), play: play);
      await c.check();
      expect(c.state.decision?.reason, UpdateReason.immediateFlowUnavailable);
      await c.launchOptionalUpdate();
      expect(play.storeOpened, isTrue);
    });

    test('unopenable store surfaces failure state', () async {
      final play = FakePlayClient()
        ..storeResult = false
        ..status = const PlayUpdateStatus(
          playEligible: true,
          updateAvailable: true,
          offeredBuild: 20,
          immediateAllowed: false,
        );
      final c = controller(mandatoryRemote(), play: play);
      await c.check();
      await c.launchOptionalUpdate();
      expect(c.state.launchFailed, isTrue);
    });

    test('flexible failure surfaces failure state', () async {
      final play = FakePlayClient()
        ..flexibleResult = UpdateFlowResult.installFailed;
      final c = controller(optionalRemote(), play: play);
      await c.check();
      await c.launchOptionalUpdate();
      expect(c.state.launchFailed, isTrue);
    });

    test('flexible cancellation is silent — no failure state', () async {
      final play = FakePlayClient()
        ..flexibleResult = UpdateFlowResult.cancelled;
      final c = controller(optionalRemote(), play: play);
      await c.check();
      await c.launchOptionalUpdate();
      expect(c.state.launchFailed, isFalse);
    });
  });
}

class _ThrowingStore implements UpdateDismissalStore {
  @override
  Future<DismissalRecord?> read() => throw StateError('corrupt');

  @override
  Future<void> write(DismissalRecord record) async {}

  @override
  Future<void> clear() async {}
}

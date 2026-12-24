// Required-page behavior — plan 4.1.2 auto-resume of interrupted immediate
// flows: exactly once per foreground entry, never a relaunch loop after
// cancellation. Plus failure-state action coverage (Retry / Open Play).
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/update/play_update_client.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_dismissal_store.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/update/update_service.dart';
import 'package:yantrago/features/update/pages/update_required_page.dart';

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
  PlayUpdateStatus status;
  int immediateLaunches = 0;
  UpdateFlowResult immediateResult = UpdateFlowResult.cancelled;

  FakePlayClient(this.status);

  @override
  Future<PlayUpdateStatus> checkAvailability() async => status;

  @override
  Future<UpdateFlowResult> startImmediate() async {
    immediateLaunches++;
    return immediateResult;
  }

  @override
  Future<UpdateFlowResult> startFlexible() async => UpdateFlowResult.cancelled;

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
    r.fetchTime = DateTime.now();
    return r;
  }

  UpdateGateController buildController(FakePlayClient play) {
    return UpdateGateController(
      service: UpdateService(
        remoteConfig: mandatoryRemote(),
        installedPackage: FakePackage(),
        clock: DateTime.now,
      ),
      playClient: play,
      installSource: FakeInstallSource(),
      dismissalStore: MemoryUpdateDismissalStore(),
    );
  }

  Future<void> pumpGate(WidgetTester tester, UpdateGateController c) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateGateProvider.overrideWith((ref) => c)],
        child: const MaterialApp(home: UpdateRequiredPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('in-progress decision auto-resumes the flow once without a tap', (
    WidgetTester tester,
  ) async {
    final play = FakePlayClient(
      const PlayUpdateStatus(
        playEligible: true,
        updateAvailable: true,
        offeredBuild: 20,
        immediateAllowed: true,
        immediateInProgress: true,
      ),
    );
    final controller = buildController(play);
    await controller.check();
    expect(controller.state.decision?.reason, UpdateReason.inProgressResume);

    await pumpGate(tester, controller);

    // No tap anywhere — the resume fired on its own, exactly once.
    expect(play.immediateLaunches, 1);
    // Cancellation returned control; no relaunch loop follows.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    expect(play.immediateLaunches, 1);
  });

  testWidgets(
    'ordinary required decision does NOT auto-launch — user chooses',
    (WidgetTester tester) async {
      final play = FakePlayClient(
        const PlayUpdateStatus(
          playEligible: true,
          updateAvailable: true,
          offeredBuild: 20,
          immediateAllowed: true,
        ),
      );
      final controller = buildController(play);
      await controller.check();
      expect(
        controller.state.decision?.reason,
        UpdateReason.belowMinimumRequired,
      );

      await pumpGate(tester, controller);

      expect(play.immediateLaunches, 0);
    },
  );

  testWidgets('failure state offers Retry and Open Google Play actions', (
    WidgetTester tester,
  ) async {
    final play = FakePlayClient(
      const PlayUpdateStatus(
        playEligible: true,
        updateAvailable: true,
        offeredBuild: 20,
        immediateAllowed: true,
      ),
    )..immediateResult = UpdateFlowResult.failedToLaunch;
    final controller = buildController(play);
    await controller.check();
    await controller.launchImmediateUpdate();

    await pumpGate(tester, controller);

    expect(find.text('Update could not be completed'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Open Google Play'), findsOneWidget);
  });

  testWidgets('healthy state shows Update now and no store fallback', (
    WidgetTester tester,
  ) async {
    final play = FakePlayClient(
      const PlayUpdateStatus(
        playEligible: true,
        updateAvailable: true,
        offeredBuild: 20,
        immediateAllowed: true,
      ),
    );
    final controller = buildController(play);
    await controller.check();

    await pumpGate(tester, controller);

    expect(find.text('Update now'), findsOneWidget);
    expect(find.text('Open Google Play'), findsNothing);
  });
}

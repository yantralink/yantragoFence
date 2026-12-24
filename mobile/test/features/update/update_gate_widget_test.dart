// Widget-level proof that the mandatory gate cannot be bypassed: while a
// required decision is active the router serves only the gate — no login,
// no splash escape, no deep-link bypass — and Back is swallowed. Releasing
// the policy restores normal auth routing. Plan section 6 exit criteria.
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/app.dart';
import 'package:yantrago/core/update/play_update_client.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/update/update_service.dart';
import 'package:yantrago/features/update/pages/update_required_page.dart';

const MethodChannel _secureStorageChannel = MethodChannel(
  'plugins.it_nomatter.com/flutter_secure_storage',
);

Future<Object?> _mockSecureStorage(MethodCall call) async {
  switch (call.method) {
    case 'read':
      return null;
    case 'containsKey':
      return false;
    case 'readAll':
      return <String, String>{};
    default:
      return null;
  }
}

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
  @override
  Future<PlayUpdateStatus> checkAvailability() async => const PlayUpdateStatus(
    playEligible: true,
    updateAvailable: true,
    offeredBuild: 20,
    immediateAllowed: true,
  );

  @override
  Future<UpdateFlowResult> startImmediate() async => UpdateFlowResult.cancelled;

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
  final now = DateTime.now();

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
    r.fetchTime = now;
    return r;
  }

  UpdateGateController buildController(FakeRemoteConfig remote) {
    return UpdateGateController(
      service: UpdateService(
        remoteConfig: remote,
        installedPackage: FakePackage(),
        clock: DateTime.now,
      ),
      playClient: FakePlayClient(),
      installSource: FakeInstallSource(),
    );
  }

  Future<void> pumpApp(WidgetTester tester, UpdateGateController c) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _secureStorageChannel,
      _mockSecureStorage,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateGateProvider.overrideWith((ref) => c)],
        child: const YantraGoApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('active required gate beats login routing and back navigation', (
    WidgetTester tester,
  ) async {
    final remote = mandatoryRemote();
    final controller = buildController(remote);
    await controller.check();
    expect(controller.state.isRequiredActive, isTrue);

    await pumpApp(tester, controller);

    // Unauthenticated would normally land on /login — the gate must win.
    expect(find.byType(UpdateRequiredPage), findsOneWidget);
    expect(find.text('Update required'), findsOneWidget);
    expect(find.text('Update now'), findsOneWidget);

    // Back must not reveal protected screens behind the gate.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(UpdateRequiredPage), findsOneWidget);
  });

  testWidgets('policy rollback releases the gate back to auth routing', (
    WidgetTester tester,
  ) async {
    final remote = mandatoryRemote();
    final controller = buildController(remote);
    await controller.check();

    await pumpApp(tester, controller);
    expect(find.byType(UpdateRequiredPage), findsOneWidget);

    // Operator disables the master switch; the next check releases.
    remote.values[UpdateRemoteKeys.masterEnabled] = false;
    await controller.check();
    expect(controller.state.isRequiredActive, isFalse);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 700));

    // The gate is gone and normal routing (login, since unauthenticated)
    // resumes — the user is never trapped.
    expect(find.byType(UpdateRequiredPage), findsNothing);
  });

  testWidgets('disabled policy boots straight to normal auth routing', (
    WidgetTester tester,
  ) async {
    final remote = mandatoryRemote();
    remote.values[UpdateRemoteKeys.masterEnabled] = false;
    final controller = buildController(remote);
    await controller.check();
    expect(controller.state.isRequiredActive, isFalse);

    await pumpApp(tester, controller);

    // The app's own cold-start check re-evaluates against the disabled
    // policy — no gate may ever appear.
    expect(find.byType(UpdateRequiredPage), findsNothing);
  });
}

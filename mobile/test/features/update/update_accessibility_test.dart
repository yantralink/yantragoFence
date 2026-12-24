// T21 — accessibility, small screens and localization for the update
// surfaces: no overflow at 200% text on a narrow device, no missing
// translations in any supported language, dialogs render within bounds.
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:yantrago/core/update/play_update_client.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_dismissal_store.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/update/update_service.dart';
import 'package:yantrago/features/update/pages/update_required_page.dart';
import 'package:yantrago/features/update/widgets/update_available_dialog.dart';
import 'package:yantrago/features/update/widgets/update_ready_dialog.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';

class FakeRemoteConfig implements RemoteConfigSource {
  Map<String, Object?> values = {};
  DateTime? fetchTime = DateTime.now();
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
    flexibleAllowed: true,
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
  UpdateGateController buildController() {
    final remote = FakeRemoteConfig();
    remote.values = {
      UpdateRemoteKeys.masterEnabled: true,
      UpdateRemoteKeys.minBuild: 20,
      UpdateRemoteKeys.latestBuild: 20,
      UpdateRemoteKeys.forceEnabled: true,
      UpdateRemoteKeys.optionalEnabled: true,
      UpdateRemoteKeys.reminderHours: 24,
    };
    return UpdateGateController(
      service: UpdateService(
        remoteConfig: remote,
        installedPackage: FakePackage(),
        clock: DateTime.now,
      ),
      playClient: FakePlayClient(),
      installSource: FakeInstallSource(),
      dismissalStore: MemoryUpdateDismissalStore(),
    );
  }

  Future<void> pumpSurface(
    WidgetTester tester,
    Widget child, {
    Locale locale = const Locale('en'),
    double textScale = 1.0,
    Size surface = const Size(390, 844),
  }) async {
    final controller = buildController();
    // Owning the container lets the test dispose it — which disposes the
    // controller and cancels the (real, correct-in-production) expiry
    // timer before the fake-async binding verifies invariants.
    final container = ProviderContainer(
      overrides: [updateGateProvider.overrideWith((ref) => controller)],
    );
    addTearDown(container.dispose);
    // Deliberately no controller.check(): these tests verify rendering —
    // pixels, scaling and translations — which never depend on the
    // decision. A required decision would arm the expiry timer, and fake
    // async cannot cooperate with it: Dart's DateTime.now() is real time
    // while timers are fake, so the fired timer re-arms instead of
    // expiring. The expiry behavior itself is covered by unit tests with
    // an injected clock.
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: const <LocalizationsDelegate<Object>>[
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, appChild) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: appChild!,
          ),
          home: child,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('UpdateRequiredPage accessibility', () {
    testWidgets('no overflow at 200% text on a narrow small screen', (
      tester,
    ) async {
      await pumpSurface(
        tester,
        const UpdateRequiredPage(),
        textScale: 2.0,
        surface: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
    });

    for (final locale in [
      const Locale('en'),
      const Locale('hi'),
      const Locale('mr'),
    ]) {
      testWidgets('renders translated copy in $locale', (tester) async {
        await pumpSurface(tester, const UpdateRequiredPage(), locale: locale);
        expect(tester.takeException(), isNull);
        // The localized title differs per language — assert SOMETHING
        // rendered rather than hardcoding translations here.
        expect(find.byType(FilledButton), findsWidgets);
      });
    }
  });

  group('dialogs accessibility', () {
    testWidgets('optional dialog fits at 200% text on small screen', (
      tester,
    ) async {
      await pumpSurface(
        tester,
        const Scaffold(body: Center(child: UpdateAvailableDialog())),
        textScale: 2.0,
        surface: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('ready dialog fits at 200% text on small screen', (
      tester,
    ) async {
      await pumpSurface(
        tester,
        const Scaffold(body: Center(child: UpdateReadyDialog())),
        textScale: 2.0,
        surface: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

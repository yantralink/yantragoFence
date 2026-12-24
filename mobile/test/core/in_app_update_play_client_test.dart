// Production Play adapter — pure mapping coverage plus seam-level behavior:
// every plugin failure degrades safely, cancellation is never an error,
// and the store fallback tries market before web. Plan section 7.
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:yantrago/core/update/in_app_update_play_client.dart';
import 'package:yantrago/core/update/play_update_client.dart';

AppUpdateInfo info({
  required UpdateAvailability availability,
  int? versionCode,
  bool immediate = false,
  bool flexible = false,
  InstallStatus install = InstallStatus.unknown,
}) {
  return AppUpdateInfo(
    updateAvailability: availability,
    immediateUpdateAllowed: immediate,
    immediateAllowedPreconditions: null,
    flexibleUpdateAllowed: flexible,
    flexibleAllowedPreconditions: null,
    availableVersionCode: versionCode,
    installStatus: install,
    packageName: 'com.yantrago.yantrago',
    clientVersionStalenessDays: null,
    updatePriority: 0,
  );
}

void main() {
  group('mapAppUpdateInfo', () {
    test('available update exposes offered code and flow permissions', () {
      final s = mapAppUpdateInfo(
        updateAvailabilityValue: 2,
        immediateAllowed: true,
        flexibleAllowed: false,
        availableVersionCode: 42,
        installStatusValue: 0,
      );
      expect(s.playEligible, isTrue);
      expect(s.updateAvailable, isTrue);
      expect(s.offeredBuild, 42);
      expect(s.immediateAllowed, isTrue);
      expect(s.flexibleAllowed, isFalse);
      expect(s.immediateInProgress, isFalse);
      expect(s.flexibleDownloaded, isFalse);
    });

    test('in-progress immediate update is both resumable and an offer', () {
      final s = mapAppUpdateInfo(
        updateAvailabilityValue: 3,
        immediateAllowed: true,
        flexibleAllowed: true,
        availableVersionCode: 42,
        installStatusValue: 0,
      );
      expect(s.immediateInProgress, isTrue);
      expect(s.updateAvailable, isTrue);
      expect(s.offeredBuild, 42);
    });

    test('no update means no offered code even if a number is present', () {
      final s = mapAppUpdateInfo(
        updateAvailabilityValue: 1,
        immediateAllowed: false,
        flexibleAllowed: false,
        availableVersionCode: 42,
        installStatusValue: 0,
      );
      expect(s.updateAvailable, isFalse);
      expect(s.offeredBuild, isNull);
    });

    test('downloaded install status marks flexible ready', () {
      final s = mapAppUpdateInfo(
        updateAvailabilityValue: 2,
        immediateAllowed: false,
        flexibleAllowed: true,
        availableVersionCode: 42,
        installStatusValue: 11,
      );
      expect(s.flexibleDownloaded, isTrue);
    });
  });

  group('adapter behavior', () {
    test('a throwing plugin degrades to unavailable, never throws', () async {
      final client = InAppUpdatePlayClient(
        checkForUpdate: () => throw StateError('no play services'),
      );
      final s = await client.checkAvailability();
      expect(s.playEligible, isFalse);
    });

    test('successful check maps through', () async {
      final client = InAppUpdatePlayClient(
        checkForUpdate: () async => info(
          availability: UpdateAvailability.updateAvailable,
          versionCode: 30,
          immediate: true,
        ),
      );
      final s = await client.checkAvailability();
      expect(s.playEligible, isTrue);
      expect(s.offeredBuild, 30);
      expect(s.immediateAllowed, isTrue);
    });

    // Launch paths refresh Play's update info first, so every launch test
    // needs a working check seam — otherwise the refresh failure alone
    // would produce failedToLaunch.
    Future<AppUpdateInfo> okCheck() async => info(
      availability: UpdateAvailability.updateAvailable,
      versionCode: 30,
    );

    test('cancellation maps to cancelled for both flows', () async {
      final client = InAppUpdatePlayClient(
        checkForUpdate: okCheck,
        performImmediate: () async => AppUpdateResult.userDeniedUpdate,
        startFlexible: () async => AppUpdateResult.userDeniedUpdate,
      );
      expect(await client.startImmediate(), UpdateFlowResult.cancelled);
      expect(await client.startFlexible(), UpdateFlowResult.cancelled);
    });

    test('plugin failure result maps to installFailed', () async {
      final client = InAppUpdatePlayClient(
        checkForUpdate: okCheck,
        performImmediate: () async => AppUpdateResult.inAppUpdateFailed,
      );
      expect(await client.startImmediate(), UpdateFlowResult.installFailed);
    });

    test('unexpected launch exceptions map to failedToLaunch', () async {
      final client = InAppUpdatePlayClient(
        checkForUpdate: okCheck,
        performImmediate: () => throw StateError('boom'),
        startFlexible: () => throw StateError('boom'),
      );
      expect(await client.startImmediate(), UpdateFlowResult.failedToLaunch);
      expect(await client.startFlexible(), UpdateFlowResult.failedToLaunch);
    });

    test('a failed info refresh prevents the launch entirely', () async {
      var launchAttempted = false;
      final client = InAppUpdatePlayClient(
        checkForUpdate: () => throw StateError('play dead'),
        performImmediate: () async {
          launchAttempted = true;
          return AppUpdateResult.success;
        },
      );
      expect(await client.startImmediate(), UpdateFlowResult.failedToLaunch);
      expect(launchAttempted, isFalse);
    });

    test('completeFlexibleInstall never throws', () async {
      final client = InAppUpdatePlayClient(
        completeFlexible: () => throw StateError('boom'),
      );
      await client.completeFlexibleInstall();
    });

    test('store fallback tries market first, web second', () async {
      final launched = <String>[];
      final client = InAppUpdatePlayClient(
        launch: (uri) async {
          launched.add(uri.toString());
          // Market scheme fails (no store app), web succeeds.
          return !uri.scheme.startsWith('market');
        },
      );
      expect(await client.openStoreListing(), isTrue);
      expect(launched, hasLength(2));
      expect(launched.first, startsWith('market://details?id='));
      expect(launched.last, startsWith('https://play.google.com/'));
    });

    test('store fallback reports failure when nothing opens', () async {
      final client = InAppUpdatePlayClient(launch: (uri) async => false);
      expect(await client.openStoreListing(), isFalse);
    });

    test('store fallback survives a throwing launcher', () async {
      final client = InAppUpdatePlayClient(
        launch: (uri) => throw StateError('no browser'),
      );
      expect(await client.openStoreListing(), isFalse);
    });
  });
}

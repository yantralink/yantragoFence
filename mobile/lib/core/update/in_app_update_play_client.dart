/// Production Play update client — adapter over the official Android
/// in-app-update API via the `in_app_update` plugin, plus the store-listing
/// fallback through url_launcher.
///
/// Every method is total: plugin errors, missing Play services and unknown
/// installer states degrade to "unavailable"/failure results — never to
/// exceptions — so the decision engine never guesses. The mapping logic is
/// pure and unit-tested; the plugin seam is injectable for that reason.
library;

import 'package:in_app_update/in_app_update.dart';
import 'package:url_launcher/url_launcher.dart';

import 'play_update_client.dart';
import 'update_decision.dart';

/// Pure mapping from the plugin's info object to our snapshot. Separated
/// from I/O so every combination is unit-testable without a method channel.
PlayUpdateStatus mapAppUpdateInfo({
  required int updateAvailabilityValue,
  required bool immediateAllowed,
  required bool flexibleAllowed,
  required int? availableVersionCode,
  required int installStatusValue,
}) {
  const updateAvailable = 2;
  const inProgress = 3;
  const downloaded = 11;
  final isInProgress = updateAvailabilityValue == inProgress;
  final hasUpdate = updateAvailabilityValue == updateAvailable || isInProgress;
  return PlayUpdateStatus(
    playEligible: true,
    updateAvailable: hasUpdate,
    // Per the plan: read the offered code only when Play reports an
    // available or in-progress update — never otherwise.
    offeredBuild: hasUpdate ? availableVersionCode : null,
    immediateAllowed: immediateAllowed,
    flexibleAllowed: flexibleAllowed,
    immediateInProgress: isInProgress,
    flexibleDownloaded: installStatusValue == downloaded,
  );
}

/// Maps plugin results to flow outcomes. Cancellation is a normal result,
/// never an error.
UpdateFlowResult mapAppUpdateResult(AppUpdateResult result) {
  switch (result) {
    case AppUpdateResult.success:
      return UpdateFlowResult.accepted;
    case AppUpdateResult.userDeniedUpdate:
      return UpdateFlowResult.cancelled;
    case AppUpdateResult.inAppUpdateFailed:
      return UpdateFlowResult.installFailed;
  }
}

class InAppUpdatePlayClient implements PlayUpdateClient {
  /// Injectable seams — production uses the plugin statics; tests substitute.
  final Future<AppUpdateInfo> Function() checkForUpdate;
  final Future<AppUpdateResult> Function() performImmediate;
  final Future<AppUpdateResult> Function() startFlexibleUpdate;
  final Future<void> Function() completeFlexible;
  final Future<bool> Function(Uri uri) launch;

  InAppUpdatePlayClient({
    Future<AppUpdateInfo> Function()? checkForUpdate,
    Future<AppUpdateResult> Function()? performImmediate,
    Future<AppUpdateResult> Function()? startFlexible,
    Future<void> Function()? completeFlexible,
    Future<bool> Function(Uri uri)? launch,
  }) : checkForUpdate = checkForUpdate ?? InAppUpdate.checkForUpdate,
       performImmediate =
           performImmediate ?? InAppUpdate.performImmediateUpdate,
       startFlexibleUpdate = startFlexible ?? InAppUpdate.startFlexibleUpdate,
       completeFlexible =
           completeFlexible ?? InAppUpdate.completeFlexibleUpdate,
       launch = launch ?? _defaultLaunch;

  static Future<bool> _defaultLaunch(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Future<PlayUpdateStatus> checkAvailability() async {
    try {
      final info = await checkForUpdate();
      return mapAppUpdateInfo(
        updateAvailabilityValue: info.updateAvailability.value,
        immediateAllowed: info.immediateUpdateAllowed,
        flexibleAllowed: info.flexibleUpdateAllowed,
        availableVersionCode: info.availableVersionCode,
        installStatusValue: info.installStatus.value,
      );
    } catch (_) {
      // Missing Play services, unowned app, sideloaded install, plugin
      // absence — all mean "cannot enforce".
      return PlayUpdateStatus.unavailable;
    }
  }

  /// The plugin caches the AppUpdateInfo from the last checkForUpdate call
  /// and reuses it for flow launches. The plan forbids reusing consumed
  /// update objects, so every launch refreshes Play's info first — a failed
  /// refresh means the launch must not proceed.
  Future<bool> _refreshUpdateInfo() async {
    try {
      await checkForUpdate();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<UpdateFlowResult> startImmediate() async {
    if (!await _refreshUpdateInfo()) return UpdateFlowResult.failedToLaunch;
    try {
      return mapAppUpdateResult(await performImmediate());
    } catch (_) {
      return UpdateFlowResult.failedToLaunch;
    }
  }

  @override
  Future<UpdateFlowResult> startFlexible() async {
    if (!await _refreshUpdateInfo()) return UpdateFlowResult.failedToLaunch;
    try {
      return mapAppUpdateResult(await startFlexibleUpdate());
    } catch (_) {
      return UpdateFlowResult.failedToLaunch;
    }
  }

  @override
  Future<void> completeFlexibleInstall() async {
    try {
      await completeFlexible();
    } catch (_) {
      // A failed completion leaves the downloaded update pending — the next
      // eligibility check surfaces it again. Nothing else to do.
    }
  }

  /// Store fallback per the plan: try the Play Store app first, then the
  /// web listing. Never downloads an APK from anywhere.
  @override
  Future<bool> openStoreListing() async {
    const id = 'com.yantrago.yantrago';
    try {
      if (await launch(Uri.parse('market://details?id=$id'))) return true;
    } catch (_) {}
    try {
      return await launch(
        Uri.parse('https://play.google.com/store/apps/details?id=$id'),
      );
    } catch (_) {
      return false;
    }
  }
}

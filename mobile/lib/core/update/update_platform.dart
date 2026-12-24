/// Production wiring for the update gate — platform adapters and Riverpod
/// providers. Everything degrades to safe defaults when a platform channel
/// is unavailable (tests, unsupported platforms, uninitialized Firebase),
/// so the gate can never appear from broken plumbing.
library;

import 'dart:io' show Platform;

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:yantrago/core/locale/locale_controller.dart';

import 'in_app_update_play_client.dart';
import 'play_update_client.dart';
import 'update_dismissal_store.dart';
import 'update_provider.dart';
import 'update_service.dart';

/// Reads the installed version through package_info_plus. A null build
/// number or unreadable channel means "unknown" — the engine then refuses
/// enforcement rather than guessing.
class PackageInfoInstalledPackage implements InstalledPackage {
  final PackageInfo? _info;
  const PackageInfoInstalledPackage(this._info);

  @override
  int? get buildNumber => int.tryParse(_info?.buildNumber ?? '');

  @override
  String get versionName => _info?.version ?? '';
}

/// Play-distribution detection. Android's installer package is the only
/// trustworthy signal available locally: `com.android.vending` means the
/// Play Store installed (and therefore owns) this copy. Sideloaded APKs,
/// adb installs and unknown installers are never hard-blocked.
class AndroidInstallSource implements InstallSource {
  final String? installerStore;
  final bool isAndroid;

  const AndroidInstallSource({
    required this.installerStore,
    required this.isAndroid,
  });

  @override
  bool get isPlayDistribution =>
      isAndroid && installerStore == 'com.android.vending';
}

/// Loads package info once per process. Never throws.
final packageInfoProvider = FutureProvider<PackageInfo?>((ref) async {
  try {
    return await PackageInfo.fromPlatform();
  } catch (_) {
    return null;
  }
});

final installedPackageProvider = Provider<InstalledPackage>((ref) {
  return PackageInfoInstalledPackage(ref.watch(packageInfoProvider).value);
});

final installSourceProvider = Provider<InstallSource>((ref) {
  final info = ref.watch(packageInfoProvider).value;
  bool isAndroid = false;
  try {
    isAndroid = Platform.isAndroid;
  } catch (_) {
    // Platform unknown (unit tests) — not a Play distribution.
  }
  return AndroidInstallSource(
    installerStore: info?.installerStore,
    isAndroid: isAndroid,
  );
});

final remoteConfigSourceProvider = Provider<RemoteConfigSource>((ref) {
  try {
    return FirebaseRemoteConfigSource(FirebaseRemoteConfig.instance);
  } catch (_) {
    // Firebase not initialized (tests, optional configuration) — the
    // disabled source yields expired snapshots that enforce nothing.
    return DisabledRemoteConfigSource();
  }
});

final updateServiceProvider = Provider<UpdateService>((ref) {
  return UpdateService(
    remoteConfig: ref.watch(remoteConfigSourceProvider),
    installedPackage: ref.watch(installedPackageProvider),
    clock: DateTime.now,
  );
});

final updateDismissalStoreProvider = Provider<UpdateDismissalStore>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  if (prefs == null) return MemoryUpdateDismissalStore();
  return SharedPrefsUpdateDismissalStore(prefs);
});

/// The real Play integration. On devices without Play services, with
/// unowned or sideloaded installs, or when the plugin is missing, the
/// adapter reports "unavailable" — which the engine translates into
/// "never enforce". Enforcement capability additionally requires an
/// enabled Firebase policy, which ships disabled by default.
final playUpdateClientProvider = Provider<PlayUpdateClient>((ref) {
  return InAppUpdatePlayClient();
});

final updateGateProvider =
    StateNotifierProvider<UpdateGateController, UpdateGateState>((ref) {
      return UpdateGateController(
        service: ref.watch(updateServiceProvider),
        playClient: ref.watch(playUpdateClientProvider),
        installSource: ref.watch(installSourceProvider),
        dismissalStore: ref.watch(updateDismissalStoreProvider),
      );
    });

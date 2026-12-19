// Golden render of the redesigned Splash screen — Phase 7. The auth
// provider is stubbed so the render stays on the splash (never navigates).

@Tags(<String>['golden'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/auth/pages/splash_page.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/push/providers/push_notification_provider.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';

import '../support/golden_fonts.dart';

class _NoAuthService implements AuthService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoPushService implements PushNotificationService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Stays in AuthLoading forever so the splash never navigates away.
class _LoadingAuthNotifier extends AuthStateNotifier {
  _LoadingAuthNotifier(Ref ref)
    : super(_NoAuthService(), _NoPushService(), ref);
}

void main() {
  Future<void> pumpSplash(
    WidgetTester tester,
    Size logicalSize, {
    bool dark = false,
  }) async {
    tester.view.physicalSize = logicalSize * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();

    // Freeze the session check mid-flight: a never-completing storage
    // read keeps AuthLoading forever, so the splash never navigates —
    // also the honest "slow/offline startup" state.
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) => Completer<dynamic>().future,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => _LoadingAuthNotifier(ref)),
        ],
        child: MaterialApp(
          theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
          locale: const Locale('mr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SplashPage(),
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pump();
    // Let the brand-mark and field PNGs finish decoding before capture.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    // Fire the page's 500ms startup-check timer so none is left pending.
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('splash — standard 390dp', (tester) async {
    await pumpSplash(tester, const Size(390, 844));
    await expectLater(
      find.byType(SplashPage),
      matchesGoldenFile('goldens/splash_standard.png'),
    );
  });

  testWidgets('splash — dark theme', (tester) async {
    await pumpSplash(tester, const Size(390, 844), dark: true);
    await expectLater(
      find.byType(SplashPage),
      matchesGoldenFile('goldens/splash_dark.png'),
    );
  });

  testWidgets('splash — tablet 800dp does not overflow', (tester) async {
    await pumpSplash(tester, const Size(800, 1280));
    expect(tester.takeException(), isNull);
  });

  testWidgets('splash — short 360×600 does not clip', (tester) async {
    await pumpSplash(tester, const Size(360, 600));
    await expectLater(
      find.byType(SplashPage),
      matchesGoldenFile('goldens/splash_short.png'),
    );
  });
}

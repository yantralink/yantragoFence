// Golden renders of the redesigned Profile screen — Phase 3 header band
// + identity card, Phase 4/5 settings groups. Providers are stubbed so
// the render never touches the network or secure storage.

@Tags(<String>['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/profile/pages/profile_page.dart';
import 'package:yantrago/features/profile/providers/profile_provider.dart';
import 'package:yantrago/features/push/providers/push_notification_provider.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/models/user.dart';

import '../support/golden_fonts.dart';

const _user = User(
  id: 'u1',
  organizationId: 'org1',
  organizationName: 'Demo Farm',
  email: '98765 43210',
  fullName: 'Shubham Hedau',
  role: 'CUSTOMER',
  phoneNumber: '98765 43210',
  active: true,
);

class _NoAuthService implements AuthService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoPushService implements PushNotificationService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuthNotifier extends AuthStateNotifier {
  _FakeAuthNotifier(Ref ref) : super(_NoAuthService(), _NoPushService(), ref) {
    state = const Authenticated(_user);
  }
}

void main() {
  Future<void> pumpProfile(
    WidgetTester tester,
    Size logicalSize, {
    double textScale = 1.0,
    bool dark = false,
    Locale? locale,
  }) async {
    tester.view.physicalSize = logicalSize * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await loadRobotoForGoldens();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref)),
          profileProvider.overrideWith((ref) => _user),
        ],
        child: MaterialApp(
          theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ProfilePage(),
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pump();
    // Wait for the farm-field PNG to finish decoding — otherwise the
    // golden races the image load and captures an empty artwork slot.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('profile — standard 390dp width', (tester) async {
    await pumpProfile(tester, const Size(390, 844));
    await expectLater(
      find.byType(ProfilePage),
      matchesGoldenFile('goldens/profile_page_standard.png'),
    );
  });

  testWidgets('profile — dark theme', (tester) async {
    await pumpProfile(tester, const Size(390, 844), dark: true);
    await expectLater(
      find.byType(ProfilePage),
      matchesGoldenFile('goldens/profile_page_dark.png'),
    );
  });

  testWidgets('profile — 390dp at 1.3x text scale', (tester) async {
    await pumpProfile(tester, const Size(390, 844), textScale: 1.3);
    await expectLater(
      find.byType(ProfilePage),
      matchesGoldenFile('goldens/profile_page_large_text.png'),
    );
  });

  testWidgets('profile — narrow 320dp width', (tester) async {
    await pumpProfile(tester, const Size(320, 700));
    await expectLater(
      find.byType(ProfilePage),
      matchesGoldenFile('goldens/profile_page_narrow.png'),
    );
  });

  testWidgets('profile — tablet 800dp does not overflow', (tester) async {
    await pumpProfile(tester, const Size(800, 1280));
    expect(tester.takeException(), isNull);
  });

  // Devanagari renders as boxes under the test font, but the pump still
  // exercises real Marathi strings through layout — catches overflow and
  // wrapping regressions on narrow screens.
  testWidgets('profile — Marathi at 320dp does not overflow', (tester) async {
    await pumpProfile(tester, const Size(320, 700), locale: const Locale('mr'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile — scrolled to logout and version', (tester) async {
    await pumpProfile(tester, const Size(390, 844));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(ProfilePage),
      matchesGoldenFile('goldens/profile_page_scrolled.png'),
    );
  });
}

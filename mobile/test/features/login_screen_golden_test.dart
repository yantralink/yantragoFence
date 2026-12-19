// Golden renders of the redesigned Login screen at narrow (320dp) and
// standard (390dp) widths — the Phase 3/7 visual deliverable. Providers
// are stubbed so the render never touches the network or secure storage.

@Tags(<String>['golden'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/auth/pages/login_page.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/core/widgets/privacy_policy_link.dart';
import 'package:yantrago/features/push/providers/push_notification_provider.dart';

import '../support/golden_fonts.dart';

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
    state = const Unauthenticated();
  }
}

/// Login never completes — keeps the button in its busy/loading state so
/// the golden captures the spinner treatment.
class _PendingAuthNotifier extends _FakeAuthNotifier {
  _PendingAuthNotifier(super.ref);

  @override
  Future<void> login({required String email, required String password}) =>
      Completer<void>().future;
}

void main() {
  Future<void> pumpLogin(
    WidgetTester tester,
    Size logicalSize, {
    double textScale = 1.0,
    bool dark = false,
    bool pendingLogin = false,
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
          authStateProvider.overrideWith(
            (ref) => pendingLogin
                ? _PendingAuthNotifier(ref)
                : _FakeAuthNotifier(ref),
          ),
        ],
        child: MaterialApp(
          theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
          home: const LoginPage(),
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pump();
    // Wait for the PNG asset to finish decoding — otherwise the golden
    // races the image load and captures an empty artwork slot.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('login — standard 390dp width', (tester) async {
    await pumpLogin(tester, const Size(390, 844));
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_standard.png'),
    );
  });

  testWidgets('login — narrow 320dp width', (tester) async {
    await pumpLogin(tester, const Size(320, 740));
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_narrow.png'),
    );
  });

  // Accessibility: system font scale up to 1.3× must not overflow or
  // clip — the layout wraps honestly instead.
  testWidgets('login — 390dp at 1.3x text scale', (tester) async {
    await pumpLogin(tester, const Size(390, 844), textScale: 1.3);
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_large_text.png'),
    );
  });

  // Dark theme — the LoginTheme.dark derived palette must keep the
  // screen legible (dark card, brightened accents).
  testWidgets('login — dark theme', (tester) async {
    await pumpLogin(tester, const Size(390, 844), dark: true);
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_dark.png'),
    );
  });

  // Very small phone — natural-size layout scrolls so the tail of the
  // card stays reachable instead of being scaled down or clipped.
  testWidgets('login — 320x560 small screen scrolls', (tester) async {
    await pumpLogin(tester, const Size(320, 560));
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_small.png'),
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -240),
    );
    await tester.pump();
    expect(find.byType(PrivacyPolicyLink).hitTestable(), findsOneWidget);
  });

  // Loading state — busy button shows the spinner + label, arrow hidden,
  // onPressed disabled (a second tap cannot fire).
  testWidgets('login — loading state', (tester) async {
    await pumpLogin(tester, const Size(390, 844), pendingLogin: true);
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'farmer@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(1), 'password123');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    // Advance the fake clock a fixed step so the indeterminate spinner
    // lands on a deterministic frame for the golden comparison.
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(LoginPage),
      matchesGoldenFile('goldens/login_page_loading.png'),
    );
  });
}

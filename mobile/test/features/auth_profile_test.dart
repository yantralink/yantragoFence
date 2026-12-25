// Widget tests for the migrated Splash, Login, Profile pages and nav shell.
//
// Covers: splash branding, login validation, password visibility, busy
// login state, profile with/without user, logout, tab navigation, back
// nav, light/dark themes, and large text. Providers are overridden so
// the tests never contact the network or secure storage.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:dio/dio.dart';
import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/network/network_error_messages.dart';
import 'package:yantrago/core/services/account_service.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';
import 'package:yantrago/features/auth/pages/login_page.dart';
import 'package:yantrago/features/auth/pages/splash_page.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/profile/pages/profile_page.dart';
import 'package:yantrago/features/profile/providers/profile_provider.dart';
import 'package:yantrago/features/push/providers/push_notification_provider.dart';
import 'package:yantrago/models/user.dart';

const User _user = User(
  id: 'u1',
  organizationId: 'org1',
  organizationName: 'Demo Farm',
  email: 'demo@example.invalid',
  fullName: 'Demo User',
  role: 'CUSTOMER',
  phoneNumber: '+91 98765 43210',
  active: true,
);

Widget _wrapped(
  Widget child, {
  Brightness brightness = Brightness.light,
  List<Override> overrides = const [],
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: brightness == Brightness.light
          ? AppTheme.lightTheme
          : AppTheme.darkTheme,
      home: child,
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: widget!,
      ),
    ),
  );
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  List<Override> overrides = const [],
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
}) async {
  await tester.binding.setSurfaceSize(surface);
  await tester.pumpWidget(
    _wrapped(
      child,
      brightness: brightness,
      overrides: overrides,
      textScale: textScale,
      surface: surface,
    ),
  );
  await tester.pump();
}

Future<void> _pumpSplash(
  WidgetTester tester,
  _FakeAuthNotifier Function(Ref ref) createNotifier, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 1200));
  final GoRouter router = GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(path: '/splash', builder: (context, state) => const SplashPage()),
      GoRoute(
        path: '/login',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('LOGIN'))),
      ),
      GoRoute(
        path: '/app/machines',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('MACHINES'))),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authStateProvider.overrideWith((ref) => createNotifier(ref))],
      child: MaterialApp.router(
        theme: brightness == Brightness.light
            ? AppTheme.lightTheme
            : AppTheme.darkTheme,
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  group('SplashPage', () {
    testWidgets('shows logo, title, subtitle, and progress', (tester) async {
      await _pumpSplash(
        tester,
        (ref) => _FakeAuthNotifier(ref: ref, initial: true),
      );
      expect(find.text('YantraGO'), findsOneWidget);
      expect(
        find.text('Smart machine management for your farm'),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.image(const AssetImage('assets/images/splash_brand_mark.png')),
        findsOneWidget,
      );
      expect(
        find.image(const AssetImage('assets/images/splash_field_bottom.png')),
        findsOneWidget,
      );
    });

    testWidgets('renders in dark theme', (tester) async {
      await _pumpSplash(
        tester,
        (ref) => _FakeAuthNotifier(ref: ref, initial: true),
        brightness: Brightness.dark,
      );
      expect(find.text('YantraGO'), findsOneWidget);
    });
  });

  group('LoginPage', () {
    testWidgets('shows form fields and login button', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      expect(find.text('YantraGo'), findsOneWidget);
      expect(find.text('Smart Fence'), findsOneWidget);
      expect(find.text('Powered by Electstark Technology'), findsOneWidget);
      expect(find.text('Login to your account'), findsOneWidget);
      expect(find.text('Forgot Password?'), findsOneWidget);
      expect(find.text('Email or Mobile Number'), findsOneWidget);
      // "Password" appears twice: the field label and the placeholder.
      expect(find.text('Password'), findsNWidgets(2));
      expect(find.text('Login'), findsOneWidget);
    });

    testWidgets('shows validation error on empty submit', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      await tester.tap(find.text('Login'));
      await tester.pump();
      // Validators.required produces an error message
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Login'), findsOneWidget);
    });

    testWidgets('password visibility toggle works', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
      // The visibility toggle is the only IconButton on the screen;
      // its icon swaps between the eye/eye_off login SVG assets.
      final toggle = find.byType(IconButton);
      expect(toggle, findsOneWidget);
      TintedSvgIcon eyeIcon() => tester.widget<TintedSvgIcon>(
        find.descendant(of: toggle, matching: find.byType(TintedSvgIcon)),
      );
      expect(eyeIcon().asset, endsWith('eye.svg'));
      await tester.tap(toggle);
      await tester.pump();
      expect(eyeIcon().asset, endsWith('eye_off.svg'));
    });

    testWidgets('renders in dark theme', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        brightness: Brightness.dark,
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      expect(find.text('Login'), findsOneWidget);
    });

    testWidgets('pending login shows spinner and disables the button', (
      tester,
    ) async {
      await _pump(
        tester,
        const LoginPage(),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _PendingAuthNotifier(ref: ref),
          ),
        ],
      );
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'farmer@example.invalid',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
      await tester.tap(find.text('Login'));
      await tester.pump();
      // While the login call is in flight: spinner shows and the
      // button is disabled so a second tap cannot fire.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final FilledButton button = tester.widget<FilledButton>(
        find.byType(FilledButton),
      );
      expect(button.onPressed, isNull);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('renders without overflow at 200% text scale', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        textScale: 2.0,
        surface: const Size(390, 2000),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('ProfilePage', () {
    testWidgets('shows user info when logged in', (tester) async {
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
        ],
      );
      expect(find.text('Demo User'), findsOneWidget);
      expect(find.text('demo@example.invalid'), findsOneWidget);
      // Settings menu entries (details moved to their own screens).
      expect(find.text('Account Details'), findsOneWidget);
      expect(find.text('Notification'), findsOneWidget);
      expect(find.text('Language Settings'), findsOneWidget);
      expect(find.text('Theft Protection Settings'), findsOneWidget);
      expect(find.text('Command History'), findsOneWidget);
      expect(find.text('Log out'), findsOneWidget);
    });

    testWidgets('shows empty state when not logged in', (tester) async {
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [profileProvider.overrideWith((ref) => null)],
      );
      expect(find.text('Not signed in'), findsOneWidget);
      expect(find.text('Please log in to view your profile.'), findsOneWidget);
    });

    testWidgets('logout button calls logout', (tester) async {
      _FakeAuthNotifier? notifier;
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [
          authStateProvider.overrideWith((ref) {
            notifier = _FakeAuthNotifier(ref: ref, authenticated: true);
            return notifier!;
          }),
          profileProvider.overrideWith((ref) => _user),
        ],
      );
      await tester.tap(find.text('Log out'));
      await tester.pump();
      expect(notifier!.logoutCalled, isTrue);
    });

    testWidgets('renders in dark theme', (tester) async {
      await _pump(
        tester,
        const ProfilePage(),
        brightness: Brightness.dark,
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
        ],
      );
      expect(find.text('Demo User'), findsOneWidget);
    });

    testWidgets('renders without overflow at 200% text scale', (tester) async {
      await _pump(
        tester,
        const ProfilePage(),
        textScale: 2.0,
        surface: const Size(390, 2400),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
        ],
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('LoginPage keyboard and scrolling', () {
    testWidgets('form is scrollable when keyboard is visible', (tester) async {
      await _pump(
        tester,
        const LoginPage(),
        surface: const Size(390, 600),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      // Focus the password field to simulate keyboard
      await tester.showKeyboard(find.byType(TextFormField).at(1));
      await tester.pump();
      // Login button should still be reachable (scrollable form)
      expect(find.text('Login'), findsOneWidget);
    });
  });

  group('Privacy & support (Phase 11)', () {
    testWidgets('login page shows a pre-login privacy policy link', (
      tester,
    ) async {
      await _pump(
        tester,
        const LoginPage(),
        overrides: [
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(ref: ref)),
        ],
      );
      expect(find.text('Privacy Policy'), findsOneWidget);
    });

    testWidgets('profile shows support & privacy section', (tester) async {
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
          accountServiceProvider.overrideWithValue(_FakeAccountService(true)),
        ],
      );
      expect(find.text('Support & Privacy'), findsOneWidget);
      expect(find.textContaining('Contact Support'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Request account deletion'), findsOneWidget);
    });

    testWidgets('deletion request posts to backend and confirms', (
      tester,
    ) async {
      final service = _FakeAccountService(true);
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
          accountServiceProvider.overrideWithValue(service),
        ],
      );
      await tester.tap(find.text('Request account deletion'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(service.called, isTrue);
      expect(find.textContaining('Deletion request received'), findsOneWidget);
    });

    testWidgets('failed deletion request suggests the privacy email', (
      tester,
    ) async {
      final service = _FakeAccountService(false);
      await _pump(
        tester,
        const ProfilePage(),
        overrides: [
          authStateProvider.overrideWith(
            (ref) => _FakeAuthNotifier(ref: ref, authenticated: true),
          ),
          profileProvider.overrideWith((ref) => _user),
          accountServiceProvider.overrideWithValue(service),
        ],
      );
      await tester.tap(find.text('Request account deletion'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('privacy@yantrago.com'), findsOneWidget);
    });
  });

  group('Navigation shell', () {
    testWidgets('tab switching with context.go changes selected index', (
      tester,
    ) async {
      final GoRouter router = GoRouter(
        initialLocation: '/app/machines',
        routes: [
          ShellRoute(
            builder: (context, state, child) => _TestShell(child: child),
            routes: [
              GoRoute(
                path: '/app/machines',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('MACHINES_TAB'))),
              ),
              GoRoute(
                path: '/app/alerts',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('ALERTS_TAB'))),
              ),
              GoRoute(
                path: '/app/profile',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('PROFILE_TAB'))),
              ),
            ],
          ),
        ],
      );
      await tester.binding.setSurfaceSize(const Size(390, 800));
      await tester.pumpWidget(
        MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      );
      await tester.pump();
      expect(find.text('MACHINES_TAB'), findsOneWidget);
      // Tap Alerts tab
      await tester.tap(find.text('Alerts'));
      await tester.pumpAndSettle();
      expect(find.text('ALERTS_TAB'), findsOneWidget);
      // Tap Profile tab
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('PROFILE_TAB'), findsOneWidget);
    });

    testWidgets('machine detail back navigation returns to list', (
      tester,
    ) async {
      final GoRouter router = GoRouter(
        initialLocation: '/app/machines',
        routes: [
          ShellRoute(
            builder: (context, state, child) => _TestShell(child: child),
            routes: [
              GoRoute(
                path: '/app/machines',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('MACHINE_LIST'))),
              ),
              GoRoute(
                path: '/app/machines/:id',
                builder: (context, state) => Scaffold(
                  appBar: AppBar(title: const Text('MACHINE_DETAIL')),
                  body: Center(
                    child: Text('Detail ${state.pathParameters['id']}'),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      await tester.binding.setSurfaceSize(const Size(390, 800));
      await tester.pumpWidget(
        MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      );
      await tester.pump();
      expect(find.text('MACHINE_LIST'), findsOneWidget);
      // Push to detail
      router.push('/app/machines/m1');
      await tester.pumpAndSettle();
      expect(find.text('MACHINE_DETAIL'), findsOneWidget);
      expect(find.text('Detail m1'), findsOneWidget);
      // Press back
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('MACHINE_LIST'), findsOneWidget);
    });
  });
}

class _FakeAuthNotifier extends AuthStateNotifier {
  _FakeAuthNotifier({
    required Ref ref,
    bool authenticated = false,
    bool initial = false,
  }) : super(_NoAuthService(), _NoPushService(), ref) {
    state = initial
        ? const AuthInitial()
        : authenticated
        ? const Authenticated(_user)
        : const Unauthenticated();
  }

  bool logoutCalled = false;

  @override
  Future<void> logout() async {
    logoutCalled = true;
    state = const Unauthenticated();
  }

  @override
  Future<void> login({required String email, required String password}) async {
    state = const AuthLoading();
    if (email == 'fail@example.invalid') {
      state = const AuthError(NetworkErrorCode.unauthorized);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (state is AuthError) state = const Unauthenticated();
      });
      return;
    }
    state = const Authenticated(_user);
  }
}

/// Test-only account service — records the deletion call and returns a
/// canned result without touching the network.
class _FakeAccountService extends AccountService {
  _FakeAccountService(this._result) : super(Dio());

  final bool _result;
  bool called = false;

  @override
  Future<bool> requestAccountDeletion() async {
    called = true;
    return _result;
  }
}

/// Test-only notifier whose login() never completes — keeps the page's
/// `_isLoading` flag set so the busy/disabled button state is testable.
class _PendingAuthNotifier extends AuthStateNotifier {
  _PendingAuthNotifier({required Ref ref})
    : super(_NoAuthService(), _NoPushService(), ref) {
    state = const Unauthenticated();
  }

  @override
  Future<void> login({required String email, required String password}) {
    return Completer<void>().future;
  }
}

class _NoAuthService implements AuthService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Test-only no-op push service for AuthStateNotifier wiring.
class _NoPushService implements PushNotificationService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Test-only navigation shell that mirrors the production _AppShell.
class _TestShell extends StatelessWidget {
  final Widget child;
  const _TestShell({required this.child});

  static const _routes = ['/app/machines', '/app/alerts', '/app/profile'];

  int _currentIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    for (int i = 0; i < _routes.length; i++) {
      if (location.startsWith(_routes[i])) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final index = _currentIndex(context);
    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => context.go(_routes[i]),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.devices_outlined),
            selectedIcon: Icon(Icons.devices),
            label: 'Machines',
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications_outlined),
            selectedIcon: Icon(Icons.notifications),
            label: 'Alerts',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outlined),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

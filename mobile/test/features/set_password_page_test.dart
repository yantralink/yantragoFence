import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/network/network_error_messages.dart';
import 'package:yantrago/features/auth/pages/set_password_page.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/push/providers/push_notification_provider.dart';
import 'package:yantrago/models/user.dart';

const User _markedUser = User(
  id: 'u1',
  organizationId: 'org1',
  email: 'customer@example.invalid',
  fullName: 'Demo Customer',
  role: 'CUSTOMER',
  active: true,
  preferredLocale: 'en',
  mustChangePassword: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final storage = <String, String>{'access_token': 'stored-access'};

  setUp(() {
    storage
      ..clear()
      ..['access_token'] = 'stored-access';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          final key = call.arguments['key'] as String?;
          if (call.method == 'read') return storage[key];
          if (call.method == 'write') {
            storage[key!] = call.arguments['value'] as String;
          }
          if (call.method == 'delete') storage.remove(key);
          if (call.method == 'deleteAll') storage.clear();
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('SetPasswordPage', () {
    testWidgets('shows both password fields, submit, and logout', (
      tester,
    ) async {
      await _pumpPage(tester);

      expect(find.text('Set a new password'), findsNWidgets(2));
      expect(find.text('New password'), findsOneWidget);
      expect(find.text('Re-enter new password'), findsOneWidget);
      expect(find.text('Save password'), findsOneWidget);
      expect(find.text('Log out'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('shows a friendly mismatch error without calling the API', (
      tester,
    ) async {
      final notifier = await _pumpPage(tester);
      await _enterPasswords(tester, 'secret123', 'different123');
      await tester.tap(find.text('Save password'));
      await tester.pump();

      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(notifier.setPasswordCalls, 0);
    });

    testWidgets('shows friendly length errors without calling the API', (
      tester,
    ) async {
      final notifier = await _pumpPage(tester);
      await _enterPasswords(tester, '12345', '12345');
      await tester.tap(find.text('Save password'));
      await tester.pump();
      expect(
        find.text('Password must be at least 6 characters'),
        findsOneWidget,
      );

      final longPassword = 'a' * 73;
      await _enterPasswords(tester, longPassword, longPassword);
      await tester.tap(find.text('Save password'));
      await tester.pump();
      expect(
        find.text('Password must be at most 72 characters'),
        findsOneWidget,
      );
      expect(notifier.setPasswordCalls, 0);
    });

    testWidgets('both password visibility toggles work independently', (
      tester,
    ) async {
      await _pumpPage(tester);
      expect(_isObscure(tester, 0), isTrue);
      expect(_isObscure(tester, 1), isTrue);

      await tester.tap(find.byType(IconButton).at(0));
      await tester.pump();
      expect(_isObscure(tester, 0), isFalse);
      expect(_isObscure(tester, 1), isTrue);

      await tester.tap(find.byType(IconButton).at(1));
      await tester.pump();
      expect(_isObscure(tester, 1), isFalse);
    });

    testWidgets('successful submit goes through the auth provider', (
      tester,
    ) async {
      final notifier = await _pumpPage(tester);
      await _enterPasswords(tester, 'new-secret', 'new-secret');
      await tester.tap(find.text('Save password'));
      await tester.pump();

      expect(notifier.setPasswordCalls, 1);
      expect(notifier.newPassword, 'new-secret');
      expect(notifier.confirmPassword, 'new-secret');
      expect(
        (notifier.state as Authenticated).user.mustChangePassword,
        isFalse,
      );
    });

    testWidgets('network failure is friendly and submit can be retried', (
      tester,
    ) async {
      final notifier = await _pumpPage(tester)
        ..nextError = NetworkErrorCode.connectionError;
      await _enterPasswords(tester, 'new-secret', 'new-secret');
      await tester.tap(find.text('Save password'));
      await tester.pump();

      expect(
        find.text('Cannot connect to server. Please check your internet.'),
        findsOneWidget,
      );
      expect(notifier.setPasswordCalls, 1);

      notifier.nextError = null;
      await tester.tap(find.text('Save password'));
      await tester.pump();
      expect(notifier.setPasswordCalls, 2);
      expect(
        (notifier.state as Authenticated).user.mustChangePassword,
        isFalse,
      );
    });

    testWidgets('submit shows progress and disables duplicate submission', (
      tester,
    ) async {
      final gate = Completer<void>();
      final notifier = await _pumpPage(tester)
        ..submitGate = gate;
      await _enterPasswords(tester, 'new-secret', 'new-secret');
      await tester.tap(find.text('Save password'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );

      gate.complete();
      await tester.pump();
      expect(notifier.setPasswordCalls, 1);
    });

    testWidgets('logout uses the auth provider', (tester) async {
      final notifier = await _pumpPage(tester);

      await tester.tap(find.text('Log out'));
      await tester.pump();

      expect(notifier.logoutCalls, 1);
      expect(notifier.state, isA<Unauthenticated>());
    });
  });
}

Future<_FakeAuthNotifier> _pumpPage(WidgetTester tester) async {
  late _FakeAuthNotifier notifier;
  await tester.binding.setSurfaceSize(const Size(390, 1200));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) {
          notifier = _FakeAuthNotifier(ref: ref);
          return notifier;
        }),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Consumer(
          builder: (context, ref, child) {
            ref.watch(authStateProvider);
            return const SetPasswordPage();
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return notifier;
}

Future<void> _enterPasswords(
  WidgetTester tester,
  String password,
  String confirmation,
) async {
  await tester.enterText(find.byType(TextFormField).at(0), password);
  await tester.enterText(find.byType(TextFormField).at(1), confirmation);
}

bool _isObscure(WidgetTester tester, int fieldIndex) {
  final field = find.byType(TextFormField).at(fieldIndex);
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  return tester.widget<EditableText>(editable).obscureText;
}

class _FakeAuthNotifier extends AuthStateNotifier {
  _FakeAuthNotifier({required Ref ref})
    : super(_FakeAuthService(), _NoPushService(), ref) {
    state = const Authenticated(_markedUser);
  }

  int setPasswordCalls = 0;
  int logoutCalls = 0;
  String? newPassword;
  String? confirmPassword;
  NetworkErrorCode? nextError;
  Completer<void>? submitGate;

  @override
  Future<NetworkErrorCode?> setPassword({
    required String newPassword,
    required String confirmPassword,
  }) async {
    setPasswordCalls++;
    this.newPassword = newPassword;
    this.confirmPassword = confirmPassword;
    if (submitGate != null) await submitGate!.future;
    if (nextError != null) return nextError;
    state = Authenticated(_markedUser.copyWith(mustChangePassword: false));
    return null;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
    state = const Unauthenticated();
  }
}

class _FakeAuthService implements AuthService {
  @override
  Future<User> getCurrentUser() async => _markedUser;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoPushService implements PushNotificationService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

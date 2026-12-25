import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/auth/password_reset_service.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/utils/validators.dart';
import 'package:yantrago/features/auth/pages/forgot_password_page.dart';
import 'package:yantrago/features/auth/pages/new_password_page.dart';
import 'package:yantrago/features/auth/pages/otp_verification_page.dart';
import 'package:yantrago/features/auth/providers/password_reset_provider.dart';

class _Service implements PasswordResetService {
  int sends = 0;
  int resets = 0;
  String? phone;
  String? verifiedId;
  String? verifiedOtp;
  String? resetToken;
  String? resetPasswordSent;
  Completer<OtpChallenge>? pending;
  RecoveryFailure? failure;
  RecoveryFailure? resetFailure;

  @override
  Future<OtpChallenge> send(String phone) async {
    sends++;
    this.phone = phone;
    if (failure != null) throw failure!;
    if (pending != null) return pending!.future;
    return (id: 'first', expiresIn: 300, resendAfter: 60);
  }

  @override
  Future<OtpChallenge> resend(String id) async {
    if (failure != null) throw failure!;
    return (id: 'next', expiresIn: 300, resendAfter: 60);
  }

  @override
  Future<VerifiedNumber> verify(String id, String otp) async {
    verifiedId = id;
    verifiedOtp = otp;
    if (failure != null) throw failure!;
    return VerifiedNumber('t' * 43, 300);
  }

  @override
  Future<void> resetPassword(String token, String password) async {
    resets++;
    resetToken = token;
    resetPasswordSent = password;
    if (resetFailure != null) throw resetFailure!;
  }
}

void main() {
  late _Service service;
  late PasswordResetNotifier flow;
  late DateTime now;
  setUp(() {
    now = DateTime.utc(2026);
    service = _Service();
    flow = PasswordResetNotifier(service, now: () => now);
  });
  tearDown(() {
    if (flow.mounted) flow.dispose();
  });

  Future<void> reachVerified() async {
    await flow.send('9000000000');
    await flow.verify('004821');
  }

  test(
    'in-flight taps and abandoned responses do not start new sessions',
    () async {
      service.pending = Completer();
      final send = flow.send('9000000000');
      await flow.send('9000000000');
      expect(service.sends, 1);
      flow.restart();
      service.pending!.complete((id: 'late', expiresIn: 300, resendAfter: 60));
      await send;
      expect(flow.state.step, RecoveryStep.idle);
      expect(flow.state.maskedPhone, isNull);
    },
  );

  test('send respects Retry-After and deadlines survive suspension', () async {
    service.failure = const RecoveryFailure('OTP_RATE_LIMITED', 93);
    await flow.send('9000000000');
    service.failure = null;
    await flow.send('9000000000');
    expect(service.sends, 1);
    now = now.add(const Duration(seconds: 93));
    flow.refreshTime();
    await flow.send('9000000000');
    expect(flow.state.remaining, 300);
    now = now.add(const Duration(minutes: 6));
    flow.refreshTime();
    expect(flow.state.restart, isTrue);
    await flow.verify('123456');
    expect(service.verifiedId, isNull);
  });

  test(
    'resend throttling leaves original code usable; verification expires independently',
    () async {
      await flow.send('9000000000');
      now = now.add(const Duration(seconds: 290));
      service.failure = const RecoveryFailure('OTP_RATE_LIMITED', 125);
      await flow.resend();
      expect(flow.state.resendWait, 125);
      service.failure = null;
      await flow.verify('004821');
      expect(service.verifiedId, 'first');
      now = now.add(const Duration(seconds: 11));
      flow.refreshTime();
      expect(flow.state.verified, isTrue);
      now = now.add(const Duration(minutes: 5));
      flow.refreshTime();
      expect(flow.state.error, 'RESET_TOKEN_INVALID');
    },
  );

  test('a locked challenge cannot verify again', () async {
    await flow.send('9000000000');
    service.failure = const RecoveryFailure('OTP_LOCKED');
    await flow.verify('123456');
    service.failure = null;
    await flow.verify('654321');
    expect(service.verifiedOtp, '123456');
    expect(flow.state.restart, isTrue);
  });

  test('reset success clears the token and ends in success state', () async {
    await reachVerified();
    expect(flow.state.resetReady, isTrue);
    await flow.resetPassword('newpass123');
    expect(service.resetToken, 't' * 43);
    expect(flow.state.success, isTrue);
    expect(flow.state.resetReady, isFalse);
    // A second tap after success must not resubmit.
    await flow.resetPassword('newpass123');
    expect(service.resets, 1);
  });

  test('reused password keeps the token valid for another attempt', () async {
    await reachVerified();
    service.resetFailure = const RecoveryFailure('PASSWORD_NOT_ALLOWED');
    await flow.resetPassword('password');
    expect(flow.state.error, 'PASSWORD_NOT_ALLOWED');
    expect(flow.state.resetReady, isTrue);
    service.resetFailure = null;
    await flow.resetPassword('brandnewpass');
    expect(flow.state.success, isTrue);
    expect(service.resets, 2);
  });

  test('short or whitespace passwords never reach the network', () async {
    await reachVerified();
    await flow.resetPassword('short1');
    await flow.resetPassword('        ');
    expect(service.resets, 0);
  });

  test(
    'network failure does not auto-resubmit; ambiguous invalid token becomes RESET_OUTCOME_UNKNOWN',
    () async {
      await reachVerified();
      service.resetFailure = const RecoveryFailure('NETWORK');
      await flow.resetPassword('newpass123');
      expect(service.resets, 1);
      expect(flow.state.error, 'NETWORK');
      expect(flow.state.resetReady, isTrue);
      // The user retries manually; the server says the token is gone —
      // perhaps the first attempt actually succeeded.
      service.resetFailure = const RecoveryFailure('RESET_TOKEN_INVALID');
      await flow.resetPassword('newpass123');
      expect(flow.state.error, 'RESET_OUTCOME_UNKNOWN');
      expect(flow.state.resetReady, isFalse);
    },
  );

  test(
    'genuinely expired token without network failure restarts the flow',
    () async {
      await reachVerified();
      service.resetFailure = const RecoveryFailure('RESET_TOKEN_INVALID');
      await flow.resetPassword('newpass123');
      expect(flow.state.error, 'RESET_TOKEN_INVALID');
      expect(flow.state.restart, isTrue);
    },
  );

  test('expired reset token cannot be submitted', () async {
    await reachVerified();
    now = now.add(const Duration(minutes: 5));
    flow.refreshTime();
    await flow.resetPassword('newpass123');
    expect(service.resets, 0);
  });

  Future<void> open(WidgetTester tester) async {
    final router = GoRouter(
      initialLocation: '/forgot-password',
      routes: [
        GoRoute(path: '/login', builder: (_, _) => const Text('Login')),
        GoRoute(
          path: '/forgot-password',
          builder: (_, _) => const ForgotPasswordPage(),
        ),
        GoRoute(
          path: '/forgot-password/verify',
          builder: (_, _) => const OtpVerificationPage(),
        ),
        GoRoute(
          path: '/forgot-password/reset',
          builder: (_, _) => const NewPasswordPage(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [passwordResetProvider.overrideWith((_) => flow)],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'entry validates, masks phone, resends and verifies a leading-zero OTP',
    (tester) async {
      await open(tester);
      await tap(tester, 'Send OTP');
      expect(
        find.text('Enter a valid 10-digit mobile number.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), '+91 9876543210');
      await tap(tester, 'Send OTP');
      expect(service.phone, '9876543210');
      expect(find.textContaining('******3210'), findsOneWidget);
      expect(find.textContaining('9876543210'), findsNothing);
      expect(find.text('Resend OTP in 01:00'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '1234');
      await tap(tester, 'Proceed');
      expect(find.text('Enter all 6 digits of the OTP.'), findsOneWidget);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 1));
      await tap(tester, 'Resend OTP');
      expect(find.text('1234'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '004821');
      await tap(tester, 'Proceed');
      expect(service.verifiedId, 'next');
      expect(service.verifiedOtp, '004821');
      expect(find.text('Mobile number verified'), findsOneWidget);
    },
  );

  testWidgets('change number abandons the current challenge', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextFormField), '9000000000');
    await tap(tester, 'Send OTP');
    await tap(tester, 'Change number');
    expect(find.byType(ForgotPasswordPage), findsOneWidget);
    expect(flow.state.step, RecoveryStep.idle);
    await tap(tester, 'Back to Login');
  });

  Future<void> reachNewPasswordPage(WidgetTester tester) async {
    await tester.enterText(find.byType(TextFormField), '9000000000');
    await tap(tester, 'Send OTP');
    await tester.enterText(find.byType(TextFormField), '004821');
    await tap(tester, 'Proceed');
    await tap(tester, 'Proceed');
    expect(find.byType(NewPasswordPage), findsOneWidget);
  }

  testWidgets(
    'full flow: verify proceeds to new password, validates and succeeds',
    (tester) async {
      await open(tester);
      await reachNewPasswordPage(tester);

      // Too short.
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'short1');
      await tester.enterText(fields.last, 'short1');
      await tap(tester, 'Reset password');
      expect(
        find.text('Password must be at least 8 characters.'),
        findsOneWidget,
      );
      expect(service.resets, 0);

      // Mismatch.
      await tester.enterText(fields.first, 'newpass123');
      await tester.enterText(fields.last, 'newpass124');
      await tap(tester, 'Reset password');
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(service.resets, 0);

      // Valid submission succeeds.
      await tester.enterText(fields.first, 'newpass123');
      await tester.enterText(fields.last, 'newpass123');
      await tap(tester, 'Reset password');
      expect(service.resetPasswordSent, 'newpass123');
      expect(find.text('Password updated'), findsOneWidget);
      await tap(tester, 'Back to Login');
      expect(find.text('Login'), findsOneWidget);
    },
  );

  testWidgets('reused password error keeps the form usable', (tester) async {
    await open(tester);
    await reachNewPasswordPage(tester);
    service.resetFailure = const RecoveryFailure('PASSWORD_NOT_ALLOWED');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'password');
    await tester.enterText(fields.last, 'password');
    await tap(tester, 'Reset password');
    expect(
      find.text(
        'You cannot reuse your current or default password. Choose a different one.',
      ),
      findsOneWidget,
    );
    expect(find.byType(NewPasswordPage), findsOneWidget);
  });

  testWidgets('expired token mid-entry offers a restart', (tester) async {
    await open(tester);
    await reachNewPasswordPage(tester);
    service.resetFailure = const RecoveryFailure('RESET_TOKEN_INVALID');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'newpass123');
    await tester.enterText(fields.last, 'newpass123');
    await tap(tester, 'Reset password');
    expect(find.text('Request a new OTP'), findsOneWidget);
    await tap(tester, 'Request a new OTP');
    expect(find.byType(ForgotPasswordPage), findsOneWidget);
    expect(flow.state.step, RecoveryStep.idle);
  });

  test('unicode password length counts code points and UTF-8 bytes', () async {
    await reachVerified();
    // 7 Devanagari code points: too short even though 21 UTF-8 bytes.
    expect(
      Validators.recoveryPassword('हिन्दीअ'),
      ValidationErrorCode.recoveryPasswordShort,
    );
    // 8 code points of multi-byte characters is fine.
    expect(Validators.recoveryPassword('हिन्दीअआ'), isNull);
    // Emojis: 8 code points, 32 bytes — valid.
    expect(Validators.recoveryPassword('😀' * 8), isNull);
    // 19 emojis = 76 UTF-8 bytes exceeds the 72-byte BCrypt ceiling.
    expect(
      Validators.recoveryPassword('😀' * 19),
      ValidationErrorCode.recoveryPasswordLong,
    );
    // Exactly 72 ASCII characters is allowed.
    expect(Validators.recoveryPassword('a' * 72), isNull);
    expect(
      Validators.recoveryPassword('a' * 73),
      ValidationErrorCode.recoveryPasswordLong,
    );
    // An astral character counts once, not as a UTF-16 surrogate pair.
    expect(Validators.recoveryPassword('abcdefg😀'), isNull);
    expect(service.resets, 0);
  });

  test(
    'PASSWORD_NOT_ALLOWED after a network failure resolves the ambiguity',
    () async {
      await reachVerified();
      service.resetFailure = const RecoveryFailure('NETWORK');
      await flow.resetPassword('newpass123');
      // The server still holds the token: reuse errors are only raised
      // after token validation, so the first attempt never committed.
      service.resetFailure = const RecoveryFailure('PASSWORD_NOT_ALLOWED');
      await flow.resetPassword('password');
      expect(flow.state.error, 'PASSWORD_NOT_ALLOWED');
      // A later invalid-token failure is now genuinely an expiry — the
      // network failure was proven innocent.
      service.resetFailure = const RecoveryFailure('RESET_TOKEN_INVALID');
      await flow.resetPassword('brandnewpass1');
      expect(flow.state.error, 'RESET_TOKEN_INVALID');
      expect(flow.state.restart, isTrue);
    },
  );

  test('the kill switch ends the flow at any step', () async {
    // Disabled at send time.
    service.failure = const RecoveryFailure('RECOVERY_DISABLED');
    await flow.send('9000000000');
    expect(flow.state.disabled, isTrue);
    expect(flow.state.restart, isFalse);
    // Disabled mid-flow during verify.
    flow.restart();
    service.failure = null;
    await flow.send('9000000000');
    service.failure = const RecoveryFailure('RECOVERY_DISABLED');
    await flow.verify('004821');
    expect(flow.state.disabled, isTrue);
    expect(flow.state.maskedPhone, isNull);
    // Disabled at reset time.
    flow.restart();
    service.failure = null;
    await reachVerified();
    service.resetFailure = const RecoveryFailure('RECOVERY_DISABLED');
    await flow.resetPassword('newpass123');
    expect(flow.state.disabled, isTrue);
    expect(flow.state.resetReady, isFalse);
  });
}

// Unicode boundary coverage for the backend-compatible password rules.
// (Appender pattern keeps the main test body unchanged.)

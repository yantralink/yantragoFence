import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/auth/password_reset_service.dart';
import 'package:yantrago/core/utils/validators.dart';

final passwordResetProvider =
    StateNotifierProvider.autoDispose<PasswordResetNotifier, RecoveryState>(
      (ref) => PasswordResetNotifier(ref.watch(passwordResetServiceProvider)),
    );

enum RecoveryStep {
  idle,
  sending,
  sent,
  resending,
  verifying,
  verified,
  resetting,
  success,
  error,
}

class RecoveryState {
  final RecoveryStep step;
  final String? maskedPhone;
  final String? error;
  final int remaining;
  final int resendWait;
  final int retryWait;
  final int revision;
  final bool resetReady;

  const RecoveryState({
    this.step = RecoveryStep.idle,
    this.maskedPhone,
    this.error,
    this.remaining = 0,
    this.resendWait = 0,
    this.retryWait = 0,
    this.revision = 0,
    this.resetReady = false,
  });

  bool get busy =>
      step == RecoveryStep.sending ||
      step == RecoveryStep.resending ||
      step == RecoveryStep.verifying ||
      step == RecoveryStep.resetting;
  bool get verified => step == RecoveryStep.verified;
  bool get success => step == RecoveryStep.success;
  bool get restart =>
      error == 'OTP_EXPIRED' ||
      error == 'OTP_LOCKED' ||
      error == 'RESET_TOKEN_INVALID';

  /// The kill switch is terminal for the flow: retrying cannot succeed
  /// while recovery is disabled, so the only honest action is Back to Login.
  bool get disabled => error == 'RECOVERY_DISABLED';
}

class PasswordResetNotifier extends StateNotifier<RecoveryState> {
  final PasswordResetService _service;
  final DateTime Function() _now;
  Timer? _timer;
  int _generation = 0;
  int _revision = 0;
  String? _id;
  String? _token;
  String? _maskedPhone;
  DateTime? _expires;
  DateTime? _resend;
  DateTime? _retry;

  PasswordResetNotifier(this._service, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      super(const RecoveryState());

  int _seconds(DateTime? deadline) {
    if (deadline == null) return 0;
    final ms = deadline.difference(_now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
  }

  DateTime _after(int seconds) => _now().add(Duration(seconds: seconds));

  void _emit(RecoveryStep step, [String? error]) {
    state = RecoveryState(
      step: step,
      maskedPhone: _maskedPhone,
      error: error,
      remaining: _seconds(_expires),
      resendWait: _seconds(_resend),
      retryWait: _seconds(_retry),
      revision: _revision,
      resetReady: _token != null,
    );
    if (state.remaining > 0 || state.retryWait > 0) {
      _timer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => refreshTime(),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void refreshTime() {
    if (_expires != null && _seconds(_expires) == 0 && !state.busy) {
      _finishExpired(_token == null ? 'OTP_EXPIRED' : 'RESET_TOKEN_INVALID');
    } else {
      _emit(state.step, state.error);
    }
  }

  void _finishExpired(String code) {
    _id = _token = null;
    _expires = _resend = _retry = null;
    _resetNetworkFailure = false;
    // Terminal teardown states never render the number, so there is no
    // reason to keep even the masked form in memory.
    _maskedPhone = null;
    _emit(RecoveryStep.error, code);
  }

  Future<void> send(String phone) async {
    if (state.busy ||
        _maskedPhone != null ||
        _seconds(_retry) > 0 ||
        Validators.recoveryMobile(phone) != null) {
      return;
    }
    await _run(RecoveryStep.sending, () async {
      final result = await _service.send(phone);
      return () {
        _maskedPhone = '******${phone.substring(6)}';
        _accept(result);
      };
    });
  }

  void _accept(OtpChallenge challenge) {
    _id = challenge.id;
    _revision++;
    _expires = _after(challenge.expiresIn);
    _resend = _after(challenge.resendAfter);
    _emit(RecoveryStep.sent);
  }

  Future<void> resend() async {
    if (!_canUseOtp || _seconds(_resend) > 0) return;
    await _run(RecoveryStep.resending, () async {
      final result = await _service.resend(_id!);
      return () => _accept(result);
    });
  }

  bool get _canUseOtp =>
      !state.busy &&
      _id != null &&
      _seconds(_expires) > 0 &&
      _seconds(_retry) == 0;

  Future<void> verify(String otp) async {
    if (!_canUseOtp || Validators.recoveryOtp(otp) != null) return;
    await _run(RecoveryStep.verifying, () async {
      final result = await _service.verify(_id!, otp);
      return () {
        _id = null;
        _token = result.token;
        _expires = _after(result.expiresIn);
        _resend = null;
        _resetNetworkFailure = false;
        _emit(RecoveryStep.verified);
      };
    });
  }

  /// Submits the new password exactly once per user action. Network
  /// failures are never retried automatically: if the response is lost the
  /// server may already have consumed the token, so a silent retry could
  /// misreport the outcome. The user decides whether to try again; if the
  /// first attempt actually succeeded, the retry surfaces
  /// RESET_TOKEN_INVALID, which we treat as an ambiguous outcome and direct
  /// the user to log in with the new password.
  Future<void> resetPassword(String password) async {
    if (state.busy ||
        _token == null ||
        _seconds(_expires) == 0 ||
        Validators.recoveryPassword(password) != null) {
      return;
    }
    final generation = _generation;
    _emit(RecoveryStep.resetting);
    try {
      await _service.resetPassword(_token!, password);
      if (!mounted || generation != _generation) return;
      _token = null;
      _expires = _resend = _retry = null;
      _maskedPhone = null;
      _emit(RecoveryStep.success);
    } catch (e) {
      if (!mounted || generation != _generation) return;
      final failure = e is RecoveryFailure
          ? e
          : const RecoveryFailure('NETWORK');
      if (failure.code == 'RESET_TOKEN_INVALID') {
        // Either the token genuinely expired — or an earlier attempt whose
        // response was lost to a network failure actually succeeded and
        // consumed it. Only the network-failure history makes it ambiguous.
        if (_resetNetworkFailure) {
          _token = null;
          _expires = _resend = _retry = null;
          _emit(RecoveryStep.error, 'RESET_OUTCOME_UNKNOWN');
        } else {
          _finishExpired('RESET_TOKEN_INVALID');
        }
        return;
      }
      if (failure.code == 'RECOVERY_DISABLED') {
        _finishExpired('RECOVERY_DISABLED');
        return;
      }
      if (failure.code == 'NETWORK') {
        _resetNetworkFailure = true;
      } else if (failure.code == 'PASSWORD_NOT_ALLOWED') {
        // The backend validates the reset token before comparing passwords,
        // so this response proves the token was never consumed — any earlier
        // network-failed attempt definitively did not commit.
        _resetNetworkFailure = false;
      }
      if (failure.retryAfter > 0) {
        _retry = _after(failure.retryAfter);
      }
      // PASSWORD_NOT_ALLOWED, VALIDATION_FAILED and transient failures keep
      // the token valid — return to the verified form so the user can pick
      // a different password or retry manually.
      _emit(RecoveryStep.verified, failure.code);
      refreshTime();
    }
  }

  bool _resetNetworkFailure = false;

  // Apply a response only while its originating recovery flow is still active.
  Future<void> _run(
    RecoveryStep step,
    Future<void Function()> Function() request,
  ) async {
    final generation = _generation;
    _emit(step);
    try {
      final apply = await request();
      if (mounted && generation == _generation) apply();
    } catch (e) {
      if (!mounted || generation != _generation) return;
      final failure = e is RecoveryFailure
          ? e
          : const RecoveryFailure('NETWORK');
      if (failure.retryAfter > 0) {
        if (step == RecoveryStep.resending) {
          _resend = _after(failure.retryAfter);
        } else {
          _retry = _after(failure.retryAfter);
        }
      }
      if (failure.code == 'OTP_LOCKED' ||
          failure.code == 'OTP_EXPIRED' ||
          (step == RecoveryStep.resending && failure.code == 'OTP_INVALID')) {
        _finishExpired(
          failure.code == 'OTP_LOCKED' ? 'OTP_LOCKED' : 'OTP_EXPIRED',
        );
      } else if (failure.code == 'RECOVERY_DISABLED') {
        _finishExpired('RECOVERY_DISABLED');
      } else {
        _emit(RecoveryStep.error, failure.code);
        refreshTime();
      }
    }
  }

  void restart() {
    _generation++;
    _id = _token = _maskedPhone = null;
    _expires = _resend = _retry = null;
    _resetNetworkFailure = false;
    _emit(RecoveryStep.idle);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _token = null;
    super.dispose();
  }
}

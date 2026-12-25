import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/network/api_client.dart';

final passwordResetServiceProvider = Provider(
  (ref) => PasswordResetService(ref.watch(apiClientProvider)),
);

typedef OtpChallenge = ({String id, int expiresIn, int resendAfter});

class VerifiedNumber {
  final String token;
  final int expiresIn;
  const VerifiedNumber(this.token, this.expiresIn);

  @override
  String toString() => 'VerifiedNumber[redacted]';
}

class RecoveryFailure implements Exception {
  final String code;
  final int retryAfter;
  const RecoveryFailure(this.code, [this.retryAfter = 0]);
}

class PasswordResetService {
  final Dio _dio;
  PasswordResetService(this._dio);

  Future<OtpChallenge> send(String phone) =>
      _challenge('send-otp', {'mobileNumber': phone});

  Future<OtpChallenge> resend(String id) =>
      _challenge('resend-otp', {'challengeId': id});

  Future<OtpChallenge> _challenge(
    String action,
    Map<String, String> body,
  ) async {
    final data = await _post(action, body);
    if (data case {
      'challengeId': String id,
      'expiresIn': int ttl,
      'resendAfter': int wait,
    } when id.isNotEmpty && ttl > 0 && wait >= 0) {
      return (id: id, expiresIn: ttl, resendAfter: wait);
    }
    throw const RecoveryFailure('INVALID_RESPONSE');
  }

  /// Completes without a value on success — the backend response carries
  /// only a human-facing message, never tokens.
  Future<void> resetPassword(String token, String password) =>
      _post('reset-password', {'resetToken': token, 'newPassword': password});

  Future<VerifiedNumber> verify(String id, String otp) async {
    final data = await _post('verify-otp', {'challengeId': id, 'otp': otp});
    if (data case {
      'resetToken': String token,
      'expiresIn': int ttl,
    } when RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token) && ttl > 0) {
      return VerifiedNumber(token, ttl);
    }
    throw const RecoveryFailure('INVALID_RESPONSE');
  }

  Future<Object?> _post(String action, Map<String, String> body) async {
    try {
      final response = await _dio.post<Object?>(
        '/api/v1/auth/forgot-password/$action',
        data: body,
        options: Options(followRedirects: false),
      );
      return response.data;
    } on DioException catch (e) {
      final response = e.response;
      final body = response?.data;
      final code = body is Map ? body['code'] : null;
      final wait = int.tryParse(response?.headers.value('retry-after') ?? '');
      throw RecoveryFailure(
        response?.statusCode == 429
            ? 'OTP_RATE_LIMITED'
            : code is String
            ? code
            : 'NETWORK',
        wait ?? 0,
      );
    }
  }
}

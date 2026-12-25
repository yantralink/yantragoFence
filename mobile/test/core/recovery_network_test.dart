import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/auth/password_reset_service.dart';
import 'package:yantrago/core/network/api_client.dart';

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int status = 401;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      '{"message":"private"}',
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        'retry-after': ['71'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Adapter adapter;
  setUp(() {
    container = ProviderContainer();
    adapter = _Adapter();
    final client = container.read(apiClientProvider);
    client.httpClientAdapter = adapter;
    client.options.headers['Authorization'] = 'Bearer test-only';
  });
  tearDown(() => container.dispose());
  test(
    '401 on all recovery POSTs never reads storage, rotates tokens or replays',
    () async {
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final dio = container.read(apiClientProvider);
      for (final step in [
        'send-otp',
        'resend-otp',
        'verify-otp',
        'reset-password',
      ]) {
        await expectLater(
          dio.post<void>('/api/v1/auth/forgot-password/$step'),
          throwsA(isA<DioException>()),
        );
      }
      expect(calls, isEmpty);
      expect(adapter.requests, hasLength(4));
      for (final request in adapter.requests) {
        expect(
          request.headers.keys.any(
            (String key) => key.toLowerCase() == 'authorization',
          ),
          isFalse,
        );
      }
    },
  );
  test('server retry delay survives Dio error normalization', () async {
    adapter.status = 429;
    await expectLater(
      container
          .read(passwordResetServiceProvider)
          .verify('challenge', '004821'),
      throwsA(
        isA<RecoveryFailure>()
            .having((e) => e.retryAfter, 'seconds', 71)
            .having((e) => e.code, 'code', 'OTP_RATE_LIMITED'),
      ),
    );
    final request = adapter.requests.single;
    expect(request.data, {'challengeId': 'challenge', 'otp': '004821'});
    expect(request.followRedirects, isFalse);
  });
}

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/auth/auth_service.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/network/network_error_messages.dart';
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
  mustChangePassword: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AuthService.setPassword', () {
    final storage = <String, String>{};
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );

    setUp(() {
      storage.clear();
      _mockSecureStorage(channel, storage);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('posts both passwords and persists the rotated token pair', () async {
      final adapter = _TokenResponseAdapter();
      final service = AuthService(_dioWith(adapter));

      await service.setPassword(
        newPassword: 'new-secret',
        confirmPassword: 'new-secret',
      );

      expect(adapter.path, '/api/v1/auth/me/password');
      expect(jsonDecode(adapter.body!), <String, dynamic>{
        'newPassword': 'new-secret',
        'confirmPassword': 'new-secret',
      });
      expect(storage['access_token'], 'rotated-access');
      expect(storage['refresh_token'], 'rotated-refresh');
    });

    test('rejects an incomplete token response', () async {
      final service = AuthService(
        _dioWith(_TokenResponseAdapter(responseBody: <String, dynamic>{})),
      );

      await expectLater(
        service.setPassword(
          newPassword: 'new-secret',
          confirmPassword: 'new-secret',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(storage, isEmpty);
    });
  });

  group('AuthStateNotifier.setPassword', () {
    test('clears the user mark after a successful change', () async {
      final service = _FakePasswordAuthService();
      final notifier = _TestAuthNotifier(service);
      await pumpEventQueue();
      notifier.seedAuthenticated();

      final result = await notifier.setPassword(
        newPassword: 'new-secret',
        confirmPassword: 'new-secret',
      );

      expect(result, isNull);
      expect(service.calls, 1);
      expect(service.newPassword, 'new-secret');
      expect(service.confirmPassword, 'new-secret');
      expect(
        (notifier.state as Authenticated).user.mustChangePassword,
        isFalse,
      );
    });

    test(
      'returns the typed network error and keeps the mark on failure',
      () async {
        final service = _FakePasswordAuthService(shouldFail: true);
        final notifier = _TestAuthNotifier(service);
        await pumpEventQueue();
        notifier.seedAuthenticated();

        final result = await notifier.setPassword(
          newPassword: 'new-secret',
          confirmPassword: 'new-secret',
        );

        expect(result, NetworkErrorCode.connectionError);
        expect(
          (notifier.state as Authenticated).user.mustChangePassword,
          isTrue,
        );
      },
    );

    test('does not call the service when unauthenticated', () async {
      final service = _FakePasswordAuthService();
      final notifier = _TestAuthNotifier(service);
      await pumpEventQueue();

      final result = await notifier.setPassword(
        newPassword: 'new-secret',
        confirmPassword: 'new-secret',
      );

      expect(result, NetworkErrorCode.unauthorized);
      expect(service.calls, 0);
    });
  });
}

void _mockSecureStorage(MethodChannel channel, Map<String, String> storage) {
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
}

Dio _dioWith(HttpClientAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
  dio.httpClientAdapter = adapter;
  return dio;
}

class _TokenResponseAdapter implements HttpClientAdapter {
  _TokenResponseAdapter({
    this.responseBody = const <String, dynamic>{
      'accessToken': 'rotated-access',
      'refreshToken': 'rotated-refresh',
    },
  });

  final Object responseBody;
  String? path;
  String? body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    path = options.path;
    final chunks = await requestStream?.toList() ?? const <Uint8List>[];
    body = utf8.decode(chunks.expand((chunk) => chunk).toList());
    return ResponseBody.fromString(
      jsonEncode(responseBody),
      200,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TestAuthNotifier extends AuthStateNotifier {
  _TestAuthNotifier(_FakePasswordAuthService service)
    : super(service, _NoPushService(), _NoRef());

  void seedAuthenticated() {
    state = const Authenticated(_markedUser);
  }
}

class _FakePasswordAuthService implements AuthService {
  _FakePasswordAuthService({this.shouldFail = false});

  final bool shouldFail;
  int calls = 0;
  String? newPassword;
  String? confirmPassword;

  @override
  Future<void> setPassword({
    required String newPassword,
    required String confirmPassword,
  }) async {
    calls++;
    this.newPassword = newPassword;
    this.confirmPassword = confirmPassword;
    if (!shouldFail) return;
    final options = RequestOptions(path: '/api/v1/auth/me/password');
    options.extra[kNetworkErrorCodeExtraKey] = NetworkErrorCode.connectionError;
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
    );
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoPushService implements PushNotificationService {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoRef implements Ref {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/auth/token_manager.dart';

/// TokenManager refresh-outcome tests — the heart of the "never log out"
/// promise: only a definitive server rejection may mark the session dead;
/// every transient failure must preserve it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockStorage = <String, String>{};
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() {
    mockStorage.clear();
    mockStorage['refresh_token'] = 'stored-refresh-token';
    TokenManager.dioFactoryOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          if (call.method == 'read') {
            return mockStorage[call.arguments['key']];
          } else if (call.method == 'write') {
            mockStorage[call.arguments['key'] as String] =
                call.arguments['value'] as String;
          } else if (call.method == 'delete') {
            mockStorage.remove(call.arguments['key']);
          } else if (call.method == 'deleteAll') {
            mockStorage.clear();
          }
          return null;
        });
  });

  tearDown(() {
    TokenManager.dioFactoryOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Dio dioResponding(int statusCode, Object? body) {
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter(statusCode: statusCode, body: body);
    return dio;
  }

  Dio dioThrowing(DioException error) {
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter(error: error);
    return dio;
  }

  group('TokenManager.refreshTokens', () {
    test('server success persists both rotated tokens', () async {
      TokenManager.dioFactoryOverride = () => dioResponding(200, {
        'accessToken': 'new-access',
        'refreshToken': 'new-refresh',
      });

      final result = await TokenManager.refreshTokens();

      expect(result, RefreshResult.success);
      expect(mockStorage['access_token'], 'new-access');
      expect(mockStorage['refresh_token'], 'new-refresh');
    });

    test('server 400 is a confirmed rejection', () async {
      TokenManager.dioFactoryOverride = () =>
          dioResponding(400, {'message': 'Refresh token has been revoked'});

      expect(await TokenManager.refreshTokens(), RefreshResult.rejected);
    });

    test('server 401 is a confirmed rejection', () async {
      TokenManager.dioFactoryOverride = () =>
          dioResponding(401, {'message': 'Invalid or expired refresh token'});

      expect(await TokenManager.refreshTokens(), RefreshResult.rejected);
    });

    test('server 5xx is transient — the session must survive', () async {
      TokenManager.dioFactoryOverride = () => dioResponding(502, 'bad gateway');

      expect(await TokenManager.refreshTokens(), RefreshResult.transient);
      // Tokens untouched — a retry later may still succeed.
      expect(mockStorage['refresh_token'], 'stored-refresh-token');
    });

    test(
      'connection timeout is transient — a network blip must not kill the session',
      () async {
        TokenManager.dioFactoryOverride = () => dioThrowing(
          DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionTimeout,
          ),
        );

        expect(await TokenManager.refreshTokens(), RefreshResult.transient);
        expect(mockStorage['refresh_token'], 'stored-refresh-token');
      },
    );

    test('no connectivity is transient', () async {
      TokenManager.dioFactoryOverride = () => dioThrowing(
        DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.connectionError,
        ),
      );

      expect(await TokenManager.refreshTokens(), RefreshResult.transient);
    });

    test('200 with malformed body is transient, not a rejection', () async {
      TokenManager.dioFactoryOverride = () =>
          dioResponding(200, {'unexpected': 'shape'});

      expect(await TokenManager.refreshTokens(), RefreshResult.transient);
    });

    test(
      'missing refresh token is unrecoverable — rejected without a network call',
      () async {
        mockStorage.clear();
        TokenManager.dioFactoryOverride = () {
          fail('no network call should happen without a refresh token');
        };

        expect(await TokenManager.refreshTokens(), RefreshResult.rejected);
      },
    );
  });
}

class _FakeAdapter implements HttpClientAdapter {
  final int? statusCode;
  final Object? body;
  final DioException? error;

  _FakeAdapter({this.statusCode, this.body, this.error});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (error != null) throw error!;
    final payload = body is String ? body as String : jsonEncode(body);
    return ResponseBody.fromString(
      payload,
      statusCode ?? 200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

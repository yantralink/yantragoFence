import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/auth/token_manager.dart';
import 'package:yantrago/core/storage/secure_storage.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';

/// Auth interceptor — injects JWT Bearer token into every request.
///
/// Per AGENTS.md rule 7: organization_id comes from JWT, never from request body.
/// The backend extracts it from the token.
class AuthInterceptor extends Interceptor {
  final Ref _ref;

  /// Serializes token refreshes: when several requests 401 at once (app
  /// resume, screen mount), exactly one /auth/refresh call runs and the
  /// others await it, then retry with the new token. Parallel refreshes
  /// of the same token trip the backend's reuse detection and wipe the
  /// session.
  Future<bool>? _refreshing;

  AuthInterceptor(this._ref);

  bool _isRecovery(RequestOptions request) =>
      request.method == 'POST' &&
      const {
        '/api/v1/auth/forgot-password/send-otp',
        '/api/v1/auth/forgot-password/resend-otp',
        '/api/v1/auth/forgot-password/verify-otp',
        '/api/v1/auth/forgot-password/reset-password',
      }.contains(request.uri.path);

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (_isRecovery(options)) {
      options.headers.removeWhere(
        (key, _) => key.toLowerCase() == 'authorization',
      );
      return handler.next(options);
    }
    if (options.path.contains('/auth/login')) {
      return handler.next(options);
    }

    final token = await SecureStorage.getAccessToken();
    if (token != null) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (_isRecovery(err.requestOptions) || err.response?.statusCode != 401) {
      return handler.next(err);
    }

    _refreshing ??= _refreshTokens().whenComplete(() => _refreshing = null);
    final refreshed = await _refreshing!;

    if (refreshed) {
      // Retry the original request with the newly stored access token.
      final newToken = await SecureStorage.getAccessToken();
      final opts = err.requestOptions;
      opts.headers['Authorization'] = 'Bearer $newToken';
      try {
        final retryResponse = await Dio().fetch(opts);
        return handler.resolve(retryResponse);
      } catch (_) {
        return handler.next(err);
      }
    }
    handler.next(err);
  }

  /// Refreshes via the app-wide serialized refresh in [TokenManager] —
  /// WebSocket controllers refresh through the same lock, so a socket
  /// reconnect and a REST 401 can never rotate the refresh token in
  /// parallel and trip the backend's reuse detection.
  ///
  /// Session teardown happens ONLY when the server explicitly rejected the
  /// refresh token. A transient failure (timeout, no connectivity, 5xx)
  /// must never wipe the session — on rural networks that would log the
  /// user out for a momentary blip. The original 401 simply propagates and
  /// the next request tries again.
  Future<bool> _refreshTokens() async {
    final result = await TokenManager.refreshTokens();
    if (result == RefreshResult.rejected) {
      // Confirmed dead session — hand teardown to the auth state so the
      // app actually navigates to login instead of dying silently in a
      // zombie state where every screen shows a generic error forever.
      try {
        await _ref.read(authStateProvider.notifier).sessionExpired();
      } catch (_) {
        // Never block error propagation on teardown.
      }
    }
    return result == RefreshResult.success;
  }
}

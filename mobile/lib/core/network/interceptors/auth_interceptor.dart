import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/auth/token_manager.dart';
import 'package:yantrago/core/locale/locale_sync_provider.dart';
import 'package:yantrago/core/storage/secure_storage.dart';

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

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Skip auth header for login endpoint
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
    if (err.response?.statusCode != 401) {
      return handler.next(err);
    }

    _refreshing ??= _refreshTokens(
      err.requestOptions,
    ).whenComplete(() => _refreshing = null);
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
  Future<bool> _refreshTokens(RequestOptions failed) async {
    final refreshed = await TokenManager.refreshTokens();
    if (!refreshed) {
      // Refresh failed — this is a CONFIRMED invalid session (the server
      // rejected both tokens). Phase 5: clear account-scoped locale sync
      // state BEFORE the storage wipe so no pending write survives with
      // dangling identity, then clear tokens.
      try {
        final userId = await SecureStorage.getUserId();
        final orgId = await SecureStorage.getOrgId();
        await _ref
            .read(localeSyncProvider.notifier)
            .accountCleared(userId: userId, organizationId: orgId);
      } catch (_) {
        // Never block the auth teardown on cleanup.
      }
      await SecureStorage.clearAll();
    }
    return refreshed;
  }
}

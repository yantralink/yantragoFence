import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:yantrago/core/config/app_config.dart';
import 'package:yantrago/core/storage/secure_storage.dart';

/// Token manager — manages JWT token storage retrieval and refresh.
///
/// Per AGENTS.md rule 20: tokens are stored in the platform keychain,
/// never in shared preferences or plain text.
class TokenManager {
  TokenManager._();

  /// Serializes token refreshes app-wide: WebSocket controllers and the
  /// REST auth interceptor may all notice an expired token at once, and
  /// parallel refreshes of the same token trip the backend's rotation
  /// reuse detection, which revokes the whole session.
  static Future<bool>? _refreshing;

  static Future<String?> getAccessToken() => SecureStorage.getAccessToken();
  static Future<String?> getRefreshToken() => SecureStorage.getRefreshToken();

  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await SecureStorage.setAccessToken(accessToken);
    await SecureStorage.setRefreshToken(refreshToken);
  }

  static Future<void> clearTokens() async {
    await SecureStorage.setAccessToken(null);
    await SecureStorage.setRefreshToken(null);
  }

  static Future<bool> hasTokens() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  /// Returns an access token that is still valid, refreshing it first if
  /// it is expired or about to expire. Returns null when no token exists
  /// or the refresh failed.
  ///
  /// WebSocket handshakes carry the token in the connect headers and the
  /// backend rejects expired ones with 401 — unlike REST calls there is
  /// no interceptor to transparently refresh, so sockets must proactively
  /// refresh before connecting. Without this, an app idle past the access
  /// token TTL reconnect-loops forever on a dead token.
  static Future<String?> getValidAccessToken() async {
    final token = await SecureStorage.getAccessToken();
    if (token == null) return null;
    if (!isExpiredOrExpiring(token)) return token;
    final refreshed = await refreshTokens();
    if (!refreshed) return null;
    return SecureStorage.getAccessToken();
  }

  /// True when the JWT is expired or expires within 30 seconds.
  /// Returns true when the expiry cannot be determined — fail safe so a
  /// malformed token is replaced rather than reused.
  static bool isExpiredOrExpiring(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;
      final payload =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              )
              as Map<String, dynamic>;
      final exp = payload['exp'];
      if (exp is! int) return true;
      final expiry = DateTime.fromMillisecondsSinceEpoch(
        exp * 1000,
        isUtc: true,
      );
      return DateTime.now().toUtc().isAfter(
        expiry.subtract(const Duration(seconds: 30)),
      );
    } catch (_) {
      return true;
    }
  }

  /// Calls POST /auth/refresh and persists BOTH rotated tokens.
  /// The backend rotates the refresh token on every call — dropping it
  /// leaves a revoked token in storage, which the next refresh then
  /// presents and triggers reuse detection (full session revocation).
  ///
  /// Does NOT wipe storage on failure: a network blip must not destroy a
  /// recoverable session. Session teardown on a confirmed-invalid refresh
  /// is owned by the REST auth interceptor.
  static Future<bool> refreshTokens() {
    _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
    return _refreshing!;
  }

  static Future<bool> _doRefresh() async {
    final refreshToken = await SecureStorage.getRefreshToken();
    if (refreshToken == null) return false;
    try {
      final response = await Dio().post(
        '${AppConfig.apiBaseUrl}/api/v1/auth/refresh',
        data: {'refreshToken': refreshToken},
      );
      if (response.statusCode == 200) {
        final data = response.data as Map<String, dynamic>;
        final newAccess = data['accessToken'] as String?;
        final newRefresh = data['refreshToken'] as String?;
        if (newAccess != null && newRefresh != null) {
          await SecureStorage.setAccessToken(newAccess);
          await SecureStorage.setRefreshToken(newRefresh);
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}

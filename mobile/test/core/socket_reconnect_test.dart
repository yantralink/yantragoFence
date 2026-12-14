import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/auth/token_manager.dart';
import 'package:yantrago/core/websocket/reconnect_backoff.dart';

String _jwtWithExp(int epochSeconds) {
  String encode(Map<String, dynamic> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${encode({'alg': 'HS256'})}.${encode({'exp': epochSeconds})}.sig';
}

void main() {
  group('ReconnectBackoff', () {
    test('delays double from 5s and are capped at 5 minutes', () {
      final backoff = ReconnectBackoff();
      final expected = [5, 10, 20, 40, 80, 160, 300, 300, 300];
      for (final seconds in expected) {
        expect(backoff.next().inSeconds, seconds);
      }
    });

    test('reset restarts from the initial delay', () {
      final backoff = ReconnectBackoff();
      backoff.next();
      backoff.next();
      backoff.next();
      backoff.reset();
      expect(backoff.next().inSeconds, 5);
    });
  });

  group('TokenManager.isExpiredOrExpiring', () {
    test('valid token with expiry in the future is not expiring', () {
      final futureExp =
          DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 900;
      expect(TokenManager.isExpiredOrExpiring(_jwtWithExp(futureExp)), isFalse);
    });

    test('expired token is expiring', () {
      final pastExp =
          DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 - 60;
      expect(TokenManager.isExpiredOrExpiring(_jwtWithExp(pastExp)), isTrue);
    });

    test('token expiring within the 30s safety window is expiring', () {
      final soonExp =
          DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 15;
      expect(TokenManager.isExpiredOrExpiring(_jwtWithExp(soonExp)), isTrue);
    });

    test('malformed token is treated as expiring (fail safe)', () {
      expect(TokenManager.isExpiredOrExpiring('not-a-jwt'), isTrue);
      expect(TokenManager.isExpiredOrExpiring('a.b.c'), isTrue);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/models/user.dart';

void main() {
  Map<String, dynamic> userJson({bool? mustChangePassword}) {
    return <String, dynamic>{
      'id': 'u1',
      'organizationId': 'org1',
      'organizationName': 'Demo Farm',
      'email': 'customer@example.invalid',
      'fullName': 'Demo Customer',
      'role': 'CUSTOMER',
      'phoneNumber': '+91 98765 43210',
      'active': true,
      'preferredLocale': 'en',
      if (mustChangePassword != null) 'mustChangePassword': mustChangePassword,
    };
  }

  group('User.mustChangePassword', () {
    test('parses a true backend value', () {
      final user = User.fromJson(userJson(mustChangePassword: true));

      expect(user.mustChangePassword, isTrue);
      expect(user.toJson()['mustChangePassword'], isTrue);
    });

    test('defaults to false for older backend responses', () {
      final user = User.fromJson(userJson());

      expect(user.mustChangePassword, isFalse);
      expect(user.toJson()['mustChangePassword'], isFalse);
    });

    test('copyWith can clear the password-change mark', () {
      final user = User.fromJson(userJson(mustChangePassword: true));

      final cleared = user.copyWith(mustChangePassword: false);

      expect(cleared.mustChangePassword, isFalse);
      expect(cleared.id, user.id);
      expect(cleared.email, user.email);
      expect(cleared.preferredLocale, user.preferredLocale);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/models/user.dart';
import 'package:yantrago/routing/app_router.dart';

const User _normalUser = User(
  id: 'u1',
  organizationId: 'org1',
  email: 'normal@example.invalid',
  fullName: 'Normal User',
  role: 'CUSTOMER',
  active: true,
);

const User _markedUser = User(
  id: 'u2',
  organizationId: 'org1',
  email: 'marked@example.invalid',
  fullName: 'Marked User',
  role: 'CUSTOMER',
  active: true,
  mustChangePassword: true,
);

void main() {
  test('Authenticated exposes the password-change mark from its user', () {
    expect(const Authenticated(_markedUser).mustChangePassword, isTrue);
    expect(const Authenticated(_normalUser).mustChangePassword, isFalse);
  });

  group('authRedirect', () {
    test('recovery is only available after resolving a signed-out session', () {
      for (final path in [
        '/forgot-password',
        '/forgot-password/verify',
        '/forgot-password/reset',
      ]) {
        expect(authRedirect(const Unauthenticated(), path), isNull);
        expect(authRedirect(const AuthLoading(), path), '/splash');
        expect(
          authRedirect(const Authenticated(_markedUser), path),
          '/set-password',
        );
        expect(
          authRedirect(const Authenticated(_normalUser), path),
          '/app/machines',
        );
      }
    });
    test('keeps splash reachable while the session is resolving', () {
      expect(authRedirect(const AuthInitial(), '/splash'), isNull);
      expect(authRedirect(const AuthLoading(), '/splash'), isNull);
    });

    test('holds unresolved auth states on splash', () {
      expect(authRedirect(const AuthInitial(), '/app/machines'), '/splash');
      expect(authRedirect(const AuthLoading(), '/login'), '/splash');
    });

    test('sends unauthenticated users away from set-password', () {
      expect(authRedirect(const Unauthenticated(), '/set-password'), '/login');
      expect(authRedirect(const Unauthenticated(), '/app/profile'), '/login');
      expect(authRedirect(const Unauthenticated(), '/login'), isNull);
    });

    test('forces a marked user to set-password from every other location', () {
      const state = Authenticated(_markedUser);

      expect(authRedirect(state, '/app/machines'), '/set-password');
      expect(authRedirect(state, '/app/profile'), '/set-password');
      expect(authRedirect(state, '/login'), '/set-password');
      expect(authRedirect(state, '/splash'), '/set-password');
      expect(authRedirect(state, '/set-password'), isNull);
    });

    test('sends users who do not need a password change away', () {
      const state = Authenticated(_normalUser);

      expect(authRedirect(state, '/set-password'), '/app/machines');
      expect(authRedirect(state, '/login'), '/app/machines');
      expect(authRedirect(state, '/app/machines'), isNull);
      expect(authRedirect(state, '/app/profile'), isNull);
    });
  });
}

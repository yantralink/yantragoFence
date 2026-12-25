// Update-gate routing precedence — plan section 6 item 3: the required
// route wins over auth redirects, splash, password reset, deep links and
// notification navigation, and releasing the gate restores normal auth
// routing. Pure-function tests against updateAwareRedirect.
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_provider.dart';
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

UpdateGateState gateWith(UpdateDecision? decision) =>
    UpdateGateState(decision: decision);

const requiredDecision = UpdateDecision(
  UpdateAction.required,
  UpdateReason.belowMinimumRequired,
  offeredBuild: 20,
);

const optionalDecision = UpdateDecision(
  UpdateAction.optional,
  UpdateReason.belowLatestOptional,
  offeredBuild: 20,
);

const noneDecision = UpdateDecision.none(UpdateReason.alreadyCurrent);

void main() {
  group('updateAwareRedirect with an active required gate', () {
    final gate = gateWith(requiredDecision);

    test('wins over the machines home route', () {
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_normalUser),
          '/app/machines',
        ),
        '/update-required',
      );
    });

    test('wins over login, splash and password reset', () {
      for (final path in [
        '/forgot-password',
        '/forgot-password/verify',
        '/forgot-password/reset',
      ]) {
        expect(
          updateAwareRedirect(gate, const Unauthenticated(), path),
          '/update-required',
        );
      }
      expect(
        updateAwareRedirect(gate, const AuthInitial(), '/splash'),
        '/update-required',
      );
      expect(
        updateAwareRedirect(gate, const Unauthenticated(), '/login'),
        '/update-required',
      );
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_markedUser),
          '/set-password',
        ),
        '/update-required',
      );
    });

    test('wins over deep links and notification navigation', () {
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_normalUser),
          '/app/machines/abc123',
        ),
        '/update-required',
      );
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_normalUser),
          '/app/notifications/42',
        ),
        '/update-required',
      );
    });

    test('does not redirect away from the gate itself', () {
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_normalUser),
          '/update-required',
        ),
        isNull,
      );
    });
  });

  group('updateAwareRedirect without a required gate', () {
    test('gate release sends the gate route back through splash', () {
      expect(
        updateAwareRedirect(
          gateWith(noneDecision),
          const Authenticated(_normalUser),
          '/update-required',
        ),
        '/splash',
      );
      // No decision at all — first check never completed — same behaviour.
      expect(
        updateAwareRedirect(
          gateWith(null),
          const Authenticated(_normalUser),
          '/update-required',
        ),
        '/splash',
      );
    });

    test('optional decisions never redirect anywhere', () {
      expect(
        updateAwareRedirect(
          gateWith(optionalDecision),
          const Authenticated(_normalUser),
          '/app/machines',
        ),
        isNull,
      );
    });

    test('normal auth routing is fully preserved', () {
      final gate = gateWith(noneDecision);
      // Unauthenticated users still land on login.
      expect(
        updateAwareRedirect(gate, const Unauthenticated(), '/app/machines'),
        '/login',
      );
      // Mandatory password change still wins over everything else.
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_markedUser),
          '/app/machines',
        ),
        '/set-password',
      );
      // Authenticated users navigating freely are untouched.
      expect(
        updateAwareRedirect(
          gate,
          const Authenticated(_normalUser),
          '/app/machines/abc',
        ),
        isNull,
      );
      // Auth resolution in progress still holds on splash.
      expect(
        updateAwareRedirect(gate, const AuthInitial(), '/app/machines'),
        '/splash',
      );
    });
  });
}

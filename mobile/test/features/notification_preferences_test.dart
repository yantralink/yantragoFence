// Tests for the catalog-driven notification preferences screen.
//
// Regression coverage for the production bug where customer-created users
// (who have no seeded preference rows) saw an empty settings screen with
// no notification types and no toggles.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/notifications/pages/notification_preferences_page.dart';
import 'package:yantrago/features/notifications/providers/notification_provider.dart';
import 'package:yantrago/models/event_catalog_entry.dart';
import 'package:yantrago/models/notification_preference.dart';

EventCatalogEntry _entry(String type, [String name = '']) {
  return EventCatalogEntry(
    eventType: type,
    displayName: name.isEmpty ? type : name,
    description: 'Description for $type',
    channels: const ['PUSH', 'IN_APP'],
  );
}

NotificationPreference _pref(
  String channel,
  String? alertType, {
  bool isEnabled = true,
  bool pushEnabled = true,
}) {
  return NotificationPreference(
    id: 'p-$channel-${alertType ?? 'all'}',
    userId: 'u1',
    organizationId: 'o1',
    channel: channel,
    alertType: alertType,
    isEnabled: isEnabled,
    pushEnabled: pushEnabled,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  group('mergeTypePreferences', () {
    test('missing rows default every type to enabled', () {
      final items = mergeTypePreferences([
        _entry('LOW_BATTERY'),
        _entry('DEVICE_OFFLINE'),
      ], const []);
      expect(items, hasLength(2));
      expect(items.every((i) => i.pushEnabled), isTrue);
    });

    test('an explicit PUSH row with pushEnabled false disables the type', () {
      final items = mergeTypePreferences(
        [_entry('LOW_BATTERY'), _entry('DEVICE_OFFLINE')],
        [_pref('PUSH', 'LOW_BATTERY', isEnabled: false, pushEnabled: false)],
      );
      expect(items[0].pushEnabled, isFalse);
      expect(items[1].pushEnabled, isTrue);
    });

    test('catch-all rows and non-PUSH channels do not affect typed state', () {
      final items = mergeTypePreferences(
        [_entry('LOW_BATTERY')],
        [
          _pref('PUSH', null, pushEnabled: false),
          _pref('IN_APP', 'LOW_BATTERY', pushEnabled: false),
        ],
      );
      expect(items.single.pushEnabled, isTrue);
    });
  });

  group('NotificationPreferencesPage', () {
    Widget wrapped(List<Override> overrides) {
      return ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const NotificationPreferencesPage(),
        ),
      );
    }

    testWidgets(
      'user with zero preference rows sees every catalog type switched on',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 1400));
        await tester.pumpWidget(
          wrapped([
            notificationEventCatalogProvider.overrideWith(
              (ref) async => [
                _entry('LOW_BATTERY'),
                _entry('DEVICE_OFFLINE'),
                _entry('SCHEDULED_ON_EXECUTED'),
              ],
            ),
            notificationPreferencesProvider.overrideWith((ref) async => []),
          ]),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('NOTIFICATION TYPES'), findsOneWidget);
        expect(find.text('Low Battery'), findsOneWidget);
        expect(find.text('Device Offline'), findsOneWidget);
        expect(find.text('Scheduled Turn On'), findsOneWidget);

        final switches = tester.widgetList<SwitchListTile>(
          find.byType(SwitchListTile),
        );
        expect(switches, hasLength(3));
        expect(switches.every((s) => s.value), isTrue);
      },
    );

    testWidgets('a stored disabled preference renders its switch off', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      await tester.pumpWidget(
        wrapped([
          notificationEventCatalogProvider.overrideWith(
            (ref) async => [_entry('FENCE_FAULT')],
          ),
          notificationPreferencesProvider.overrideWith(
            (ref) async => [
              _pref(
                'PUSH',
                'FENCE_FAULT',
                isEnabled: false,
                pushEnabled: false,
              ),
            ],
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(tile.value, isFalse);
    });

    testWidgets('tapping a toggle writes the PUSH preference for that type', (
      tester,
    ) async {
      String? capturedChannel;
      String? capturedAlertType;
      bool? capturedEnabled;

      await tester.binding.setSurfaceSize(const Size(390, 1400));
      await tester.pumpWidget(
        wrapped([
          notificationEventCatalogProvider.overrideWith(
            (ref) async => [_entry('MACHINE_MOVING')],
          ),
          notificationPreferencesProvider.overrideWith((ref) async => []),
          setPreferenceProvider.overrideWith(
            (ref) => _RecordingSetPreferenceNotifier(
              ref,
              onSet: (channel, alertType, isEnabled) {
                capturedChannel = channel;
                capturedAlertType = alertType;
                capturedEnabled = isEnabled;
              },
            ),
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byType(SwitchListTile));
      await tester.pump();

      expect(capturedChannel, 'PUSH');
      expect(capturedAlertType, 'MACHINE_MOVING');
      expect(capturedEnabled, isFalse);
    });

    testWidgets('unknown catalog types fall back to the backend display name', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      await tester.pumpWidget(
        wrapped([
          notificationEventCatalogProvider.overrideWith(
            (ref) async => [_entry('FUTURE_TYPE', 'Future Alert Name')],
          ),
          notificationPreferencesProvider.overrideWith((ref) async => []),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Future Alert Name'), findsOneWidget);
    });

    testWidgets('a failed write shows an error snackbar', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      await tester.pumpWidget(
        wrapped([
          notificationEventCatalogProvider.overrideWith(
            (ref) async => [_entry('LOW_BATTERY')],
          ),
          notificationPreferencesProvider.overrideWith((ref) async => []),
          setPreferenceProvider.overrideWith(
            (ref) => _FailingSetPreferenceNotifier(ref),
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byType(SwitchListTile));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Could not update the preference. Please try again.'),
        findsOneWidget,
      );
    });
  });
}

class _RecordingSetPreferenceNotifier extends SetPreferenceNotifier {
  final void Function(String channel, String? alertType, bool isEnabled) onSet;

  _RecordingSetPreferenceNotifier(super.ref, {required this.onSet});

  @override
  Future<void> setPreference({
    required String channel,
    String? alertType,
    required bool isEnabled,
    bool? pushEnabled,
  }) async {
    onSet(channel, alertType, isEnabled);
    state = const AsyncData(null);
  }
}

class _FailingSetPreferenceNotifier extends SetPreferenceNotifier {
  _FailingSetPreferenceNotifier(super.ref);

  @override
  Future<void> setPreference({
    required String channel,
    String? alertType,
    required bool isEnabled,
    bool? pushEnabled,
  }) async {
    state = AsyncError(Exception('network'), StackTrace.current);
  }
}

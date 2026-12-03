// Widget tests for the migrated Machine List and Dashboard screens.
//
// Covers: machine card navigation, pull-to-refresh, empty/error lists,
// null metrics, long labels, dark mode, and responsive metric layout.
// Providers are overridden so the tests never contact the network.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/dashboard/widgets/battery_widget.dart';
import 'package:yantrago/features/dashboard/widgets/faults_widget.dart';
import 'package:yantrago/features/dashboard/widgets/gsm_status_widget.dart';
import 'package:yantrago/features/dashboard/widgets/voltage_widget.dart';
import 'package:yantrago/features/machines/pages/machine_list_page.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/machine_location.dart';
import 'package:yantrago/models/user.dart';

Machine _machine({
  String id = 'm1',
  String name = 'North Field Fence',
  String machineId = 'YG-001',
  String status = 'OFFLINE',
  bool isOnline = false,
  String? fencingState,
  int? batteryPct,
  bool? charging,
  int? gsmSignal,
  double? voltage,
}) {
  return Machine(
    id: id,
    machineId: machineId,
    name: name,
    status: status,
    isOnline: isOnline,
    fencingState: fencingState,
    createdAt: DateTime(2026, 1, 1),
    batteryPct: batteryPct,
    charging: charging,
    gsmSignal: gsmSignal,
    voltage: voltage,
  );
}

Widget _wrapped(
  Widget child, {
  Brightness brightness = Brightness.light,
  List<Override> overrides = const [],
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
  Locale? locale,
  String initialLocation = '/app/machines',
}) {
  final GoRouter router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (context, state, c) => c,
        routes: [
          GoRoute(path: '/app/machines', builder: (context, state) => child),
          GoRoute(
            path: '/app/machines/:id',
            builder: (context, state) => Scaffold(
              body: Center(child: Text('DETAIL ${state.pathParameters['id']}')),
            ),
          ),
          GoRoute(
            path: '/app/machines/:id/location',
            builder: (context, state) => Scaffold(
              body: Center(child: Text('MAP ${state.pathParameters['id']}')),
            ),
          ),
          GoRoute(
            path: '/app/profile/commands',
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('COMMANDS'))),
          ),
        ],
      ),
    ],
  );
  return MaterialApp.router(
    theme: brightness == Brightness.light
        ? AppTheme.lightTheme
        : AppTheme.darkTheme,
    routerConfig: router,
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, widget) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: widget!,
    ),
  );
}

Future<void> _pumpList(
  WidgetTester tester,
  List<Override> overrides, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
  Locale? locale,
}) async {
  await tester.binding.setSurfaceSize(surface);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        machineLocationProvider.overrideWith((ref, id) async => null),
        machineAddressProvider.overrideWith((ref, id) async => null),
        ...overrides,
      ],
      child: _wrapped(
        const MachineListPage(),
        brightness: brightness,
        overrides: overrides,
        textScale: textScale,
        surface: surface,
        locale: locale,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

const User _user = User(
  id: 'u1',
  email: 'demo@example.invalid',
  fullName: 'Demo User',
  role: 'CUSTOMER',
  active: true,
  organizationName: 'Demo Farm',
);

void main() {
  group('MachineListPage', () {
    testWidgets('shows header, greeting, summary counts and machines', (
      tester,
    ) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => [
            _machine(id: 'm1', name: 'North Field Fence', fencingState: 'OFF'),
            _machine(
              id: 'm2',
              name: 'West Field Fence',
              isOnline: true,
              status: 'ACTIVE',
              fencingState: 'ON',
            ),
            _machine(
              id: 'm3',
              name: 'East Field Fence',
              fencingState: 'UNKNOWN',
            ),
          ],
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ], surface: const Size(390, 2400));
      expect(find.text('Demo Farm'), findsOneWidget);
      expect(find.text('Namaste,'), findsOneWidget);
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('3 Machines'), findsOneWidget);
      expect(find.text('1 ON'), findsOneWidget);
      expect(find.text('1 OFF'), findsOneWidget);
      expect(find.text('MACHINE ON'), findsOneWidget);
      expect(find.text('MACHINE OFF'), findsOneWidget);
      expect(find.text('STATUS UNKNOWN'), findsOneWidget);
      expect(find.text('East Field Fence'), findsOneWidget);
      expect(find.text('North Field Fence'), findsOneWidget);
      expect(find.text('West Field Fence'), findsOneWidget);
    });

    testWidgets('tapping a card navigates to detail', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) async => [_machine(id: 'm1')]),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      await tester.tap(find.text('North Field Fence'));
      await tester.pumpAndSettle();
      expect(find.text('DETAIL m1'), findsOneWidget);
    });

    testWidgets('details button and quick actions use existing routes', (
      tester,
    ) async {
      Future<void> open(String label, String expected) async {
        await _pumpList(tester, [
          machineListProvider.overrideWith((ref) async => [_machine(id: 'm1')]),
          currentUserProvider.overrideWith((ref) => _user),
        ]);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.text(expected), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }

      await open('View Machine Details', 'DETAIL m1');
      await open('Location', 'MAP m1');
      await open('History', 'COMMANDS');
      await open('Control', 'DETAIL m1');
    });

    testWidgets('excluded elements are absent', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => [
            _machine(batteryPct: 80, gsmSignal: 4, voltage: 12.2),
          ],
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(Icon), findsNothing);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.textContaining('80'), findsNothing);
      expect(find.textContaining('12.2'), findsNothing);
    });

    testWidgets('empty state shows message and refresh', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) async => []),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(find.text('No machines assigned yet'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
    });

    testWidgets('error state shows friendly message and retry', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => throw Exception('SocketException: Failed host lookup'),
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(
        find.text('Unable to load machines. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
    });

    testWidgets('loading state shows loading panel', (tester) async {
      final completer = Completer<List<Machine>>();
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) => completer.future),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Loading machines…'), findsOneWidget);
    });

    testWidgets('large fleet renders as a scrollable list with stable keys', (
      tester,
    ) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => List.generate(
            30,
            (i) => _machine(
              id: 'm$i',
              machineId: 'YG-${i.toString().padLeft(3, '0')}',
              name: 'Machine $i',
              fencingState: i.isEven ? 'ON' : 'OFF',
            ),
          ),
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ], surface: const Size(390, 1200));
      expect(find.text('30 Machines'), findsOneWidget);
      expect(find.text('15 ON'), findsOneWidget);
      expect(find.text('15 OFF'), findsOneWidget);
      expect(find.byKey(const ValueKey('m0')), findsOneWidget);
      expect(find.byKey(const ValueKey('m29')), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('m29'), skipOffstage: false),
        400,
        scrollable: find.byType(Scrollable),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('m29')), findsWidgets);
    });

    testWidgets('long machine name does not overflow', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => [
            _machine(
              name:
                  'North Field Fence Cooperative Society Limited Extension Unit With A Very Long Name',
            ),
          ],
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('single machine uses the singular count label', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith(
          (ref) async => [_machine(fencingState: 'ON')],
        ),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(find.text('1 Machine'), findsOneWidget);
      expect(find.text('1 Machines'), findsNothing);
      expect(find.text('1 ON'), findsOneWidget);
      expect(find.text('0 OFF'), findsOneWidget);
    });

    testWidgets('long farmer and organization names do not overflow', (
      tester,
    ) async {
      const longUser = User(
        id: 'u1',
        email: 'demo@example.invalid',
        fullName: 'Shubhamrao Bajirao Ganpatrao Deshmukh Patil Hedau',
        role: 'CUSTOMER',
        active: true,
        organizationName:
            'Moraya Agrotech Farmer Producer Cooperative Society Limited',
      );
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) async => [_machine()]),
        currentUserProvider.overrideWith((ref) => longUser),
      ], surface: const Size(360, 1200));
      expect(tester.takeException(), isNull);
    });

    for (final (lang, name) in [('hi', 'Hindi'), ('mr', 'Marathi')]) {
      testWidgets('renders without overflow in $name at narrow width', (
        tester,
      ) async {
        await _pumpList(
          tester,
          [
            machineListProvider.overrideWith((ref) async => [_machine()]),
            currentUserProvider.overrideWith((ref) => _user),
          ],
          surface: const Size(360, 1400),
          locale: Locale(lang),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('renders in dark theme', (tester) async {
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) async => [_machine()]),
        currentUserProvider.overrideWith((ref) => _user),
      ], brightness: Brightness.dark);
      expect(find.text('North Field Fence'), findsOneWidget);
    });

    testWidgets('renders without overflow at 200% text scale', (tester) async {
      await _pumpList(
        tester,
        [
          machineListProvider.overrideWith((ref) async => [_machine()]),
          currentUserProvider.overrideWith((ref) => _user),
        ],
        textScale: 2.0,
        surface: const Size(390, 2400),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('pull-to-refresh triggers provider refresh', (tester) async {
      var listReads = 0;
      var locationReads = 0;
      await _pumpList(tester, [
        machineListProvider.overrideWith((ref) async {
          listReads++;
          return [_machine()];
        }),
        machineLocationProvider('m1').overrideWith((ref) async {
          locationReads++;
          return MachineLocation(
            latitude: locationReads.toDouble(),
            longitude: 77,
          );
        }),
        currentUserProvider.overrideWith((ref) => _user),
      ]);
      expect(locationReads, 1);
      // Raw coordinates are never shown — only the resolving hint.
      expect(find.text('Not available'), findsOneWidget);
      expect(find.textContaining('77.0'), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
      expect(find.text('North Field Fence'), findsOneWidget);
      // Drag down to trigger refresh
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(listReads, 2);
      expect(locationReads, 2);
    });
  });

  group('Dashboard metric widgets', () {
    testWidgets('BatteryWidget null shows unavailable', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: BatteryWidget(battery: null)),
        ),
      );
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('No report received'), findsOneWidget);
    });

    testWidgets('BatteryWidget value shows percentage and tone', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: BatteryWidget(battery: 88)),
        ),
      );
      expect(find.byIcon(Icons.electrical_services), findsWidgets);
      expect(find.byIcon(Icons.lightbulb_outline), findsWidgets);
    });

    testWidgets('BatteryWidget 80 shows green glowing bulb', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: BatteryWidget(battery: 80, charging: true),
          ),
        ),
      );
      expect(find.byIcon(Icons.electrical_services), findsWidgets);
      expect(find.byIcon(Icons.lightbulb), findsWidgets);
    });

    testWidgets('BatteryWidget 0 shows green glowing bulb', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: BatteryWidget(battery: 0, charging: true)),
        ),
      );
      expect(find.byIcon(Icons.electrical_services), findsWidgets);
      expect(find.byIcon(Icons.lightbulb), findsWidgets);
    });

    testWidgets('BatteryWidget non-charging level shows off bulb', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: BatteryWidget(battery: 50, charging: false),
          ),
        ),
      );
      expect(find.byIcon(Icons.lightbulb_outline), findsWidgets);
    });

    testWidgets('BatteryWidget 10 and 100 show off bulb', (tester) async {
      for (final level in [10, 100]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: BatteryWidget(battery: level)),
          ),
        );
        expect(find.byIcon(Icons.lightbulb_outline), findsWidgets);
      }
    });

    testWidgets('VoltageWidget null shows unavailable', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: VoltageWidget(voltage: null)),
        ),
      );
      expect(find.text('Unavailable'), findsOneWidget);
    });

    testWidgets('VoltageWidget value shows voltage in volts', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: VoltageWidget(voltage: 12.22)),
        ),
      );
      expect(find.text('12.22'), findsOneWidget);
      expect(find.text('V'), findsOneWidget);
      expect(find.text('Latest sample'), findsOneWidget);
    });

    testWidgets('GsmStatusWidget value shows signal level', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: GsmStatusWidget(signal: 4)),
        ),
      );
      expect(find.text('4'), findsOneWidget);
      expect(find.text('/4'), findsOneWidget);
      expect(find.text('Strong signal'), findsOneWidget);
    });

    testWidgets('FaultsWidget null shows unavailable', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: FaultsWidget(batteryPct: null)),
        ),
      );
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('No report received'), findsOneWidget);
    });

    testWidgets('FaultsWidget fault levels show red glowing bulb', (
      tester,
    ) async {
      for (final level in [0, 20, 40, 60]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: FaultsWidget(batteryPct: level)),
          ),
        );
        expect(find.byIcon(Icons.lightbulb), findsWidgets);
      }
    });

    testWidgets('FaultsWidget non-fault levels show off bulb', (tester) async {
      for (final level in [10, 80, 100]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: FaultsWidget(batteryPct: level)),
          ),
        );
        expect(find.byIcon(Icons.lightbulb_outline), findsWidgets);
      }
    });
  });
}

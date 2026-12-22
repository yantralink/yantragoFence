// Widget tests for the migrated Machine Details reference screen.
//
// Covers: available data, missing fields, long identifiers, telemetry
// unavailable state, command pending presentation, map navigation,
// light/dark themes, and large text. Providers are overridden so the
// tests never contact the network, secure storage, or maps.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:stomp_dart_client/stomp_frame.dart';

import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/commands/providers/command_socket_provider.dart';
import 'package:yantrago/features/machines/pages/machine_detail_page.dart';
import 'package:yantrago/features/machines/widgets/details/detail_header.dart';
import 'package:yantrago/features/machines/widgets/details/detail_info_card.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_hero.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/features/schedules/providers/schedule_provider.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/machine_location.dart';
import 'package:yantrago/models/telemetry.dart';

import 'status_fixture.dart';

Machine _machine({
  String id = 'm1',
  String name = 'North Field Fence',
  String machineId = 'YG-001',
  String? imei = '000000000000001',
  String status = 'OFFLINE',
  bool? ignitionOn,
  bool isOnline = false,
  String? protocolType = 'CONCOX_V5',
  String? model,
  String? simNumber,
  int? batteryPct,
  bool? charging,
  int? gsmSignal,
  double? voltage,
}) {
  return Machine(
    id: id,
    machineId: machineId,
    name: name,
    imei: imei,
    status: status,
    ignitionOn: ignitionOn,
    ignitionUpdatedAt: ignitionOn == null ? null : DateTime.now(),
    isOnline: isOnline,
    protocolType: protocolType,
    model: model,
    simNumber: simNumber,
    createdAt: DateTime(2026, 1, 1),
    batteryPct: batteryPct,
    charging: charging,
    gsmSignal: gsmSignal,
    voltage: voltage,
  );
}

MachineLocation _location() => const MachineLocation(
  machineId: 'm1',
  latitude: 18.520430,
  longitude: 73.856740,
);

GoRouter _router({required Widget child}) {
  return GoRouter(
    initialLocation: '/app/machines/m1',
    routes: [
      ShellRoute(
        builder: (context, state, c) => c,
        routes: [
          GoRoute(
            path: '/app/machines/:id',
            builder: (context, state) =>
                MachineDetailPage(machineId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/machines/:id/location',
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('MAP PAGE'))),
          ),
        ],
      ),
    ],
  );
}

Widget _wrapped(
  Widget child, {
  Brightness brightness = Brightness.light,
  List<Override> overrides = const [],
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
}) {
  return MaterialApp.router(
    theme: brightness == Brightness.light
        ? AppTheme.lightTheme
        : AppTheme.darkTheme,
    routerConfig: _router(child: child),
    builder: (context, widget) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: widget!,
    ),
  );
}

Future<void> _pump(
  WidgetTester tester,
  List<Override> overrides, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  Size surface = const Size(390, 1200),
}) async {
  await tester.binding.setSurfaceSize(surface);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: _wrapped(
        const MachineDetailPage(machineId: 'm1'),
        brightness: brightness,
        overrides: overrides,
        textScale: textScale,
        surface: surface,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

List<Override> _overrides({
  required Machine machine,
  MachineLocation? location,
  Object? addressError,
  bool pending = false,
  Telemetry restTelemetry = Telemetry.empty,
  Telemetry? liveTelemetry,
  CommandNotifier? commandNotifier,
  Machine Function()? currentMachine,
}) {
  return <Override>[
    machineDetailProvider(
      'm1',
    ).overrideWith((ref) async => currentMachine?.call() ?? machine),
    machineLocationProvider('m1').overrideWith((ref) async => location),
    machineTelemetryProvider('m1').overrideWith((ref) async => restTelemetry),
    // Stub the telemetry socket so tests never open a real WebSocket.
    telemetrySocketProvider('m1').overrideWith(
      (ref) => _StubTelemetrySocketController(ref, 'm1', liveTelemetry),
    ),
    if (addressError != null)
      machineAddressProvider(
        'm1',
      ).overrideWith((ref) async => throw addressError)
    else
      machineAddressProvider('m1').overrideWith((ref) async => null),
    commandProvider.overrideWith(
      (ref) =>
          commandNotifier ??
          _FakeCommandNotifier(
            pending,
            onCommandTerminal: (machineId, status) =>
                refreshAfterCommandTerminal(ref, machineId, status),
          ),
    ),
    // Stub the schedule card so it never hits the network.
    machineScheduleProvider('m1').overrideWith((ref) async => null),
    // Stub the command socket so it never opens a real WebSocket in tests.
    commandSocketProvider(
      'm1',
    ).overrideWith((ref) => _StubCommandSocketController(ref, 'm1')),
  ];
}

class _FakeCommandNotifier extends CommandNotifier {
  _FakeCommandNotifier(bool pending, {super.onCommandTerminal}) : super(Dio()) {
    state = CommandState(pending: pending);
  }
  @override
  Future<void> sendCommand({
    required String machineId,
    required String imei,
    required String commandType,
  }) async {}
}

/// Stub command socket controller — disables auto-connect so tests never
/// open a real WebSocket.
class _StubCommandSocketController extends CommandSocketController {
  _StubCommandSocketController(super.ref, super.machineId)
    : super(autoConnect: false);
  @override
  Future<void> connect() async {}
}

/// Stub telemetry socket controller — holds a fixed live-frame state so
/// tests can exercise the grid's live-vs-REST merge without a WebSocket.
class _StubTelemetrySocketController extends TelemetrySocketController {
  _StubTelemetrySocketController(super.ref, super.machineId, Telemetry? initial)
    : super(autoConnect: false) {
    state = initial;
  }
  @override
  Future<void> connect() async {}
}

/// Recording command notifier — captures every sendCommand payload and can
/// hold the send in-flight (to test repeated-tap lockout) or fail it.
class _RecordingCommandNotifier extends CommandNotifier {
  _RecordingCommandNotifier({
    this.fail = false,
    this.hangInFlight = false,
    this.failInProgress = false,
  }) : super(Dio());
  final bool fail;
  final bool hangInFlight;
  final bool failInProgress;
  final List<String> sent = <String>[];
  final List<Completer<void>> completers = <Completer<void>>[];

  @override
  Future<void> sendCommand({
    required String machineId,
    required String imei,
    required String commandType,
  }) async {
    sent.add('$commandType|$machineId|$imei');
    if (hangInFlight) {
      final completer = Completer<void>();
      completers.add(completer);
      await completer.future;
    }
    if (failInProgress) {
      throw CommandInProgressException();
    }
    if (fail) {
      throw DioException(requestOptions: RequestOptions());
    }
  }
}

void main() {
  testWidgets('shows machine name in app bar', (tester) async {
    await _pump(tester, _overrides(machine: _machine()));
    expect(find.text('North Field Fence'), findsOneWidget);
  });

  testWidgets('shows running chip from reported ACC ON', (tester) async {
    await _pump(
      tester,
      _overrides(machine: _machine(ignitionOn: true, isOnline: true)),
    );
    expect(find.text('Machine Running'), findsOneWidget);
  });

  testWidgets('shows stopped chip from reported ACC OFF even offline', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine(ignitionOn: false)));
    expect(find.text('Machine Stopped'), findsOneWidget);
  });

  testWidgets('unreported ACC shows neutral hero, never ON or OFF', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine()));
    expect(find.text('Status unavailable'), findsOneWidget);
    final hero = find.byType(MachineStatusHero);
    expect(
      find.descendant(of: hero, matching: find.text('Machine Running')),
      findsNothing,
    );
    expect(
      find.descendant(of: hero, matching: find.text('Machine Stopped')),
      findsNothing,
    );
  });

  testWidgets('live ACC frame flips hero and status card together', (
    tester,
  ) async {
    // REST carries no ACC report; a fresh live frame reports ignition ON.
    // Hero and Machine Status card both read the merged telemetry, so
    // they must agree.
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        liveTelemetry: Telemetry(
          ignitionOn: true,
          ignitionUpdatedAt: DateTime.now(),
          timestamp: DateTime.now(),
          receivedAt: DateTime.now(),
        ),
      ),
    );
    final hero = find.byType(MachineStatusHero);
    expect(
      find.descendant(of: hero, matching: find.text('Machine Running')),
      findsOneWidget,
    );
    // The Machine Status card shows ON — exactly once across the grid.
    expect(find.text('ON'), findsOneWidget);
  });

  testWidgets('live ACC off overrides a REST-reported ON consistently', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(ignitionOn: true),
        restTelemetry: Telemetry(ignitionOn: true, timestamp: DateTime.now()),
        liveTelemetry: Telemetry(
          ignitionOn: false,
          ignitionUpdatedAt: DateTime.now(),
          timestamp: DateTime.now(),
          receivedAt: DateTime.now(),
        ),
      ),
    );
    final hero = find.byType(MachineStatusHero);
    expect(
      find.descendant(of: hero, matching: find.text('Machine Stopped')),
      findsOneWidget,
    );
    expect(find.text('OFF'), findsOneWidget);
    expect(find.text('ON'), findsNothing);
  });

  testWidgets('rule reload updates the open screen without new raw telemetry', (
    tester,
  ) async {
    final deadline = DateTime.now().toUtc().add(const Duration(minutes: 15));
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          deviceId: 'd1',
          battery: 40,
          voltage: 12,
          ignitionOn: true,
          ignitionUpdatedAt: DateTime.now(),
          machineStatus: decision(false, true, validUntil: deadline),
        ),
      ),
    );
    expect(find.bySemanticsLabel('No fault'), findsOneWidget);
    expect(find.bySemanticsLabel('Charging'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MachineDetailPage)),
    );
    final controller = container.read(telemetrySocketProvider('m1').notifier);
    void send(int revision, String fault, String charging) {
      controller.handleTelemetryFrame(
        StompFrame(
          command: 'MESSAGE',
          headers: const {},
          body: jsonEncode({
            'machineId': 'm1',
            'deviceId': 'd1',
            'machineStatus': {
              'revision': revision,
              'rulesVersion': 2,
              'fenceFault': fault,
              'charging': charging,
              'validUntil': deadline.toIso8601String(),
            },
          }),
        ),
      );
    }

    send(2, 'ON', 'ON');
    await tester.pump();
    expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
    expect(find.bySemanticsLabel('Charging'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    send(3, 'UNKNOWN', 'UNKNOWN');
    send(2, 'ON', 'ON');
    await tester.pump();
    expect(find.bySemanticsLabel('Fault present'), findsNothing);
    expect(find.bySemanticsLabel('Charging'), findsNothing);
    expect(find.bySemanticsLabel('No fault'), findsNothing);
  });

  testWidgets('hero and status card switch when a live ACC frame arrives', (
    tester,
  ) async {
    // Start with ACC off in the REST snapshot and no live frame at all.
    await _pump(
      tester,
      _overrides(
        machine: _machine(ignitionOn: false),
        restTelemetry: Telemetry(ignitionOn: false, timestamp: DateTime.now()),
      ),
    );
    final hero = find.byType(MachineStatusHero);
    expect(
      find.descendant(of: hero, matching: find.text('Machine Stopped')),
      findsOneWidget,
    );
    expect(find.text('OFF'), findsOneWidget);

    // A telemetry frame reporting ignition ON arrives over the socket.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MachineDetailPage)),
    );
    container
        .read(telemetrySocketProvider('m1').notifier)
        .handleTelemetryFrame(
          StompFrame(
            command: 'MESSAGE',
            headers: const {},
            body:
                '{"machineId":"m1","ignitionOn":true,"timestamp":"${DateTime.now().toUtc().toIso8601String()}"}',
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.descendant(of: hero, matching: find.text('Machine Running')),
      findsOneWidget,
    );
    expect(find.text('ON'), findsOneWidget);
    expect(find.text('OFF'), findsNothing);
  });

  testWidgets('hero shows the actual last connected time', (tester) async {
    final seen = DateTime.now().subtract(const Duration(hours: 3));
    await _pump(
      tester,
      _overrides(
        machine: Machine(
          id: 'm1',
          machineId: 'YG-001',
          name: 'North Field Fence',
          status: 'ACTIVE',
          isOnline: true,
          ignitionOn: true,
          createdAt: DateTime(2026, 1, 1),
          lastSeenAt: seen,
        ),
      ),
    );
    expect(find.textContaining('Last connected'), findsWidgets);
    expect(find.textContaining('3 h ago'), findsOneWidget);
  });

  testWidgets('hero never fabricates an update time when none exists', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine(ignitionOn: false)));
    expect(find.textContaining('Not available'), findsWidgets);
  });

  testWidgets('status card shows centered extra-bold ON, header shows none', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(machine: _machine(ignitionOn: true, isOnline: true)),
    );
    final value = tester.widget<Text>(find.text('ON'));
    expect(value.textAlign, TextAlign.center);
    expect(value.style?.fontWeight, FontWeight.w800);
    expect(
      find.descendant(
        of: find.byType(MachineDetailHeader),
        matching: find.text('ON'),
      ),
      findsNothing,
    );
  });

  testWidgets('status card shows OFF for a confirmed-off machine', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine(ignitionOn: false)));
    expect(find.text('OFF'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MachineDetailHeader),
        matching: find.text('OFF'),
      ),
      findsNothing,
    );
  });

  testWidgets('hero surface is green for ON and red for OFF', (tester) async {
    await _pump(
      tester,
      _overrides(machine: _machine(ignitionOn: true, isOnline: true)),
    );
    Container heroBox(String text) {
      final el =
          find
                  .ancestor(
                    of: find.text(text),
                    matching: find.byType(Container),
                  )
                  .evaluate()
                  .first
                  .widget
              as Container;
      return el;
    }

    final onBox = heroBox('Machine Running');
    expect(
      (onBox.decoration as BoxDecoration).color,
      const Color(0xFFE8F6EC),
      reason: 'ON hero must use the soft green surface',
    );
  });

  testWidgets('hero surface is red for OFF with deep-red headline', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine(ignitionOn: false)));
    final el =
        find
                .ancestor(
                  of: find.text('Machine Stopped'),
                  matching: find.byType(Container),
                )
                .evaluate()
                .first
                .widget
            as Container;
    expect(
      (el.decoration as BoxDecoration).color,
      const Color(0xFFFDE9E8),
      reason: 'OFF hero must use the soft red surface',
    );
    final headline = tester.widget<Text>(find.text('Machine Stopped'));
    expect(headline.style?.color, const Color(0xFFB91C1C));
  });

  testWidgets('unknown hero uses neither the ON nor the OFF surface', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine()));
    final el =
        find
                .ancestor(
                  of: find.text('Status unavailable'),
                  matching: find.byType(Container),
                )
                .evaluate()
                .first
                .widget
            as Container;
    final color = (el.decoration as BoxDecoration).color;
    expect(color, isNot(const Color(0xFFE8F6EC)));
    expect(color, isNot(const Color(0xFFFDE9E8)));
  });

  testWidgets('tapping back pops to the machine list route', (tester) async {
    final router = GoRouter(
      initialLocation: '/app/machines/m1',
      routes: [
        ShellRoute(
          builder: (context, state, c) => c,
          routes: [
            GoRoute(
              path: '/app/machines',
              builder: (context, state) =>
                  const Scaffold(body: Center(child: Text('LIST PAGE'))),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      MachineDetailPage(machineId: state.pathParameters['id']!),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(machine: _machine(ignitionOn: true)),
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('LIST PAGE'), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('LIST PAGE'), findsOneWidget);
  });

  testWidgets('back navigation control is present', (tester) async {
    await _pump(tester, _overrides(machine: _machine()));
    expect(find.byTooltip('Back'), findsOneWidget);
  });

  testWidgets('info grid shows unavailable state, not fabricated values', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine()));
    // Battery, signal and voltage read honestly unavailable; charging and
    // fence fault show only an unlit bulb plus the no-report line; machine
    // status reads unknown rather than guessing.
    expect(find.text('Not available'), findsNWidgets(3));
    expect(find.text('State unknown'), findsWidgets);
    expect(find.text('No report received'), findsNWidgets(4));
    // The battery card shows no fallback detail under its empty value.
    expect(find.text('No voltage report'), findsNothing);
    // No fabricated percentages, voltages or signal levels.
    expect(find.text('0%'), findsNothing);
    expect(find.text('0.00 V'), findsNothing);
    expect(find.text('0/4'), findsNothing);
    expect(find.text('24.2'), findsNothing);
    expect(find.text('88'), findsNothing);
  });

  testWidgets('telemetry grid shows voltage from machine fallback', (
    tester,
  ) async {
    // Use a Completer that never completes so the telemetry provider stays loading,
    // forcing the grid to fall back to the machine's voltage field.
    final completer = Completer<Telemetry>();
    await _pump(tester, [
      machineDetailProvider(
        'm1',
      ).overrideWith((ref) async => _machine(voltage: 12.22)),
      machineLocationProvider('m1').overrideWith((ref) async => null),
      machineTelemetryProvider('m1').overrideWith((ref) => completer.future),
      machineAddressProvider('m1').overrideWith((ref) async => null),
      commandProvider.overrideWith((ref) => _FakeCommandNotifier(false)),
    ]);
    // Voltage should show the machine's voltage value while telemetry is loading.
    expect(find.text('12.22 V'), findsOneWidget);
  });

  testWidgets('long machine name and IMEI do not overflow', (tester) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(
          name: 'North Field Fence Cooperative Society Limited Extension Unit',
          imei: '1234567890123456789012345678901234567890',
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing optional fields are not shown as blank rows', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(model: null, simNumber: null, protocolType: null),
      ),
    );
    expect(find.text('Model'), findsNothing);
    expect(find.text('SIM'), findsNothing);
    expect(find.text('Protocol'), findsNothing);
  });

  testWidgets('location card shows coordinates when available', (tester) async {
    await _pump(tester, _overrides(machine: _machine(), location: _location()));
    expect(find.textContaining('18.520430'), findsOneWidget);
  });

  testWidgets('location card shows no-location state when missing', (
    tester,
  ) async {
    await _pump(tester, _overrides(machine: _machine(), location: null));
    expect(find.text('No location data available'), findsOneWidget);
  });

  testWidgets('fence fault shows red even while the machine is ON', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(ignitionOn: true, isOnline: true),
        restTelemetry: Telemetry(machineStatus: decision(true, false)),
      ),
    );
    // Machine power and fence fault are independent: the hero is green
    // while the fault card is red.
    expect(find.text('Machine Running'), findsOneWidget);
    // The fault is signaled by the red bulb alone — no text label.
    expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
    expect(find.text('Fault present'), findsNothing);
    expect(find.bySemanticsLabel('No fault'), findsNothing);
  });

  testWidgets('healthy fence shows green independent of power OFF', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(ignitionOn: false),
        restTelemetry: Telemetry(machineStatus: decision(false, false)),
      ),
    );
    expect(find.text('Machine Stopped'), findsOneWidget);
    expect(find.bySemanticsLabel('No fault'), findsOneWidget);
    expect(find.bySemanticsLabel('Fault present'), findsNothing);
  });

  testWidgets('signal card uses the existing 0-4 thresholds', (tester) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(gsmSignal: 4, timestamp: DateTime.now()),
      ),
    );
    expect(find.text('4/4'), findsOneWidget);
    expect(find.text('Strong signal'), findsNothing);
  });

  testWidgets('server charging wins over both raw power and battery', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          charging: false,
          battery: 20,
          machineStatus: decision(false, true),
          timestamp: DateTime.now(),
        ),
      ),
    );
    // Charging is signaled by the lit bulb alone — no text label.
    expect(find.bySemanticsLabel('Charging'), findsOneWidget);
    expect(find.text('Charging'), findsNothing);
    expect(find.bySemanticsLabel('Not charging'), findsNothing);
    expect(find.bySemanticsLabel('No fault'), findsOneWidget);
  });

  testWidgets('server OFF keeps both bulbs off despite raw power', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          charging: true,
          battery: 0,
          machineStatus: decision(false, false),
          timestamp: DateTime.now(),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Not charging'), findsOneWidget);
    expect(find.bySemanticsLabel('Charging'), findsNothing);
    expect(find.bySemanticsLabel('No fault'), findsOneWidget);
  });

  testWidgets(
    'absent, expired or unknown decisions never fall back to raw levels',
    (tester) async {
      for (final snapshot in [
        null,
        decision(null, null),
        decision(true, true, validUntil: DateTime.utc(2000)),
      ]) {
        await _pump(
          tester,
          _overrides(
            machine: _machine(),
            restTelemetry: Telemetry(
              charging: true,
              battery: 0,
              machineStatus: snapshot,
              timestamp: DateTime.now(),
            ),
          ),
        );
        expect(find.bySemanticsLabel('Not charging'), findsNothing);
        expect(find.bySemanticsLabel('No fault'), findsNothing);
        expect(find.bySemanticsLabel('Charging'), findsNothing);
        expect(find.bySemanticsLabel('Fault present'), findsNothing);
      }
    },
  );

  testWidgets(
    'server validForMs countdown is preferred over the absolute deadline',
    (tester) async {
      await _pump(
        tester,
        _overrides(
          machine: _machine(),
          restTelemetry: Telemetry.fromJson({
            'deviceId': 'd1',
            'machineStatus': {
              'revision': 1,
              'rulesVersion': 1,
              'fenceFault': 'ON',
              'charging': 'ON',
              'validUntil': '2000-01-01T00:00:00Z',
              'validForMs': 900000,
            },
          }),
        ),
      );
      expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
      expect(find.bySemanticsLabel('Charging'), findsOneWidget);
    },
  );

  testWidgets('both server flags light the bulbs without a battery report', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          charging: false,
          machineStatus: decision(true, true),
          timestamp: DateTime.now(),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
    expect(find.bySemanticsLabel('Charging'), findsOneWidget);
  });

  testWidgets('fault-only decision ignores raw percentage', (tester) async {
    for (final level in [60, 100]) {
      await _pump(
        tester,
        _overrides(
          machine: _machine(),
          restTelemetry: Telemetry(
            charging: true,
            battery: level,
            machineStatus: decision(true, false),
            timestamp: DateTime.now(),
          ),
        ),
      );
      expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
      expect(find.bySemanticsLabel('Not charging'), findsOneWidget);
    }
  });

  testWidgets('battery card derives percentage from the voltage window', (
    tester,
  ) async {
    // 12.0 V in the 10.5–13.5 lead-acid window is exactly 50%.
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(voltage: 12.0, timestamp: DateTime.now()),
      ),
    );
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('2.5 V'), findsNothing);
  });

  testWidgets('battery card is unavailable at zero voltage, never 0%', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(voltage: 0, timestamp: DateTime.now()),
      ),
    );
    final batteryLabel = find.text('Battery');
    expect(batteryLabel, findsOneWidget);
    // Zero voltage means no report — never a fabricated 0%.
    expect(find.text('0%'), findsNothing);
    expect(find.text('No voltage report'), findsNothing);
  });

  testWidgets('battery card shows only the percentage, no zone descriptions', (
    tester,
  ) async {
    // UI refinement: the battery card carries the percentage alone —
    // Battery Level / Battery Low / Battery Full descriptions removed.
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(voltage: 13.5, timestamp: DateTime.now()),
      ),
    );
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Battery Full'), findsNothing);
    expect(find.text('Battery Level'), findsNothing);
    expect(find.text('Battery Low'), findsNothing);
  });

  testWidgets('ON/OFF buttons are present and tappable', (tester) async {
    await _pump(tester, _overrides(machine: _machine()));
    expect(find.text('Turn ON'), findsOneWidget);
    expect(find.text('Turn OFF'), findsOneWidget);
  });

  testWidgets('command confirmation note is shown', (tester) async {
    await _pump(tester, _overrides(machine: _machine()));
    expect(
      find.text('Machine state changes only after device confirmation.'),
      findsOneWidget,
    );
  });

  testWidgets('loading state shows loading panel, not blank', (tester) async {
    // Use a Completer that never completes so the provider stays loading.
    final completer = Completer<Machine>();
    await _pump(tester, <Override>[
      machineDetailProvider('m1').overrideWith((ref) => completer.future),
      machineLocationProvider('m1').overrideWith((ref) async => null),
      machineAddressProvider('m1').overrideWith((ref) async => null),
      commandProvider.overrideWith((ref) => _FakeCommandNotifier(false)),
    ]);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Loading machine…'), findsOneWidget);
  });

  testWidgets('error state shows friendly message, not raw exception', (
    tester,
  ) async {
    await _pump(tester, <Override>[
      machineDetailProvider('m1').overrideWith(
        (ref) async => throw Exception('SocketException: Failed host lookup'),
      ),
      machineLocationProvider('m1').overrideWith((ref) async => null),
      machineAddressProvider('m1').overrideWith((ref) async => null),
      commandProvider.overrideWith((ref) => _FakeCommandNotifier(false)),
    ]);
    expect(
      find.text('Unable to load this machine. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('SocketException'), findsNothing);
  });

  testWidgets('renders in dark theme', (tester) async {
    await _pump(
      tester,
      _overrides(machine: _machine()),
      brightness: Brightness.dark,
    );
    expect(find.text('North Field Fence'), findsOneWidget);
  });

  testWidgets('renders without overflow at 200% text scale', (tester) async {
    await _pump(
      tester,
      _overrides(machine: _machine()),
      textScale: 2.0,
      surface: const Size(390, 2400),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders without overflow at narrow width', (tester) async {
    await _pump(
      tester,
      _overrides(machine: _machine()),
      surface: const Size(320, 1600),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('lower live revision is rejected in favor of REST', (
    tester,
  ) async {
    final now = DateTime.now();
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          machineStatus: decision(true, false, revision: 2),
          timestamp: now,
        ),
        liveTelemetry: Telemetry(
          machineStatus: decision(false, true),
          timestamp: now.subtract(const Duration(minutes: 3)),
          receivedAt: now,
        ),
      ),
    );
    expect(find.bySemanticsLabel('Fault present'), findsOneWidget);
    expect(find.bySemanticsLabel('Not charging'), findsOneWidget);
    expect(find.bySemanticsLabel('No fault'), findsNothing);
    expect(find.bySemanticsLabel('Charging'), findsNothing);
  });

  testWidgets('newer live frame overrides REST snapshot', (tester) async {
    final now = DateTime.now();
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          machineStatus: decision(true, false),
          timestamp: now.subtract(const Duration(minutes: 10)),
        ),
        liveTelemetry: Telemetry(
          machineStatus: decision(false, true, revision: 2),
          timestamp: now,
          receivedAt: now,
        ),
      ),
    );
    expect(find.bySemanticsLabel('Charging'), findsOneWidget);
    expect(find.bySemanticsLabel('No fault'), findsOneWidget);
    expect(find.bySemanticsLabel('Fault present'), findsNothing);
    // Both states are bulb-only — no text labels.
    expect(find.text('Charging'), findsNothing);
    expect(find.text('No fault'), findsNothing);
  });

  testWidgets('all six info cards share one width and one height', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(ignitionOn: true, isOnline: true),
        restTelemetry: Telemetry(
          battery: 60,
          gsmSignal: 4,
          voltage: 12.6,
          timestamp: DateTime.now(),
        ),
      ),
    );
    final cards = find.byType(DetailInfoCard);
    expect(cards, findsNWidgets(6));
    final sizes = tester
        .widgetList(cards)
        .indexed
        .map((entry) => tester.getSize(cards.at(entry.$1)));
    expect(sizes.toSet(), hasLength(1));
  });

  testWidgets('expired higher revision cannot restore older REST certainty', (
    tester,
  ) async {
    final now = DateTime.now();
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        restTelemetry: Telemetry(
          machineStatus: decision(true, false),
          timestamp: now.subtract(const Duration(minutes: 10)),
        ),
        liveTelemetry: Telemetry(
          machineStatus: decision(
            false,
            true,
            revision: 2,
            validUntil: DateTime.utc(2000),
          ),
          timestamp: now,
          receivedAt: now.subtract(const Duration(minutes: 6)),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Fault present'), findsNothing);
    expect(find.bySemanticsLabel('No fault'), findsNothing);
  });

  testWidgets('acknowledged command updates the status without a refresh', (
    tester,
  ) async {
    // What the backend returns for the machine — ACC flips once the
    // device reports the new ignition state after the command.
    var ignitionOn = false;
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        currentMachine: () => _machine(ignitionOn: ignitionOn),
      ),
    );
    expect(find.text('Machine Stopped'), findsWidgets);
    expect(find.text('Machine Running'), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MachineDetailPage)),
    );
    // The page itself must keep the command socket alive.
    expect(container.exists(commandSocketProvider('m1')), isTrue);

    ignitionOn = true;
    container
        .read(commandSocketProvider('m1').notifier)
        .handleCommandStatusFrame(
          StompFrame(
            command: 'MESSAGE',
            headers: const {},
            body: '{"commandId":"c1","machineId":"m1","status":"DONE"}',
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Machine Running'), findsWidgets);
    expect(find.text('Machine Stopped'), findsNothing);
  });

  testWidgets('Turn ON sends FENCING_ON with machine id and imei', (
    tester,
  ) async {
    final notifier = _RecordingCommandNotifier();
    await _pump(
      tester,
      _overrides(machine: _machine(), commandNotifier: notifier),
    );
    await tester.ensureVisible(find.text('Turn ON'));
    await tester.pump();
    await tester.tap(find.text('Turn ON'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(notifier.sent, <String>['FENCING_ON|m1|000000000000001']);
  });

  testWidgets('Turn OFF sends FENCING_OFF', (tester) async {
    final notifier = _RecordingCommandNotifier();
    await _pump(
      tester,
      _overrides(machine: _machine(), commandNotifier: notifier),
    );
    await tester.ensureVisible(find.text('Turn OFF'));
    await tester.pump();
    await tester.tap(find.text('Turn OFF'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(notifier.sent, <String>['FENCING_OFF|m1|000000000000001']);
  });

  testWidgets('in-flight command disables both controls — no repeated taps', (
    tester,
  ) async {
    final notifier = _RecordingCommandNotifier(hangInFlight: true);
    await _pump(
      tester,
      _overrides(machine: _machine(), commandNotifier: notifier),
    );
    await tester.ensureVisible(find.text('Turn ON'));
    await tester.pump();
    await tester.tap(find.text('Turn ON'));
    await tester.pump();
    // While the send is in flight, tapping OFF must not send anything.
    await tester.tap(find.text('Turn OFF'), warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.text('Turn ON'), warnIfMissed: false);
    await tester.pump();
    expect(notifier.sent, hasLength(1));
    // The pending spinner replaces the tapped control's power icon.
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    // Complete the send so the test can finish cleanly.
    notifier.completers.single.complete();
    await tester.pump();
  });

  testWidgets(
    'after sending, snackbar awaits acknowledgement and never claims success',
    (tester) async {
      final notifier = _RecordingCommandNotifier();
      await _pump(
        tester,
        _overrides(machine: _machine(), commandNotifier: notifier),
      );
      await tester.ensureVisible(find.text('Turn ON'));
      await tester.pump();
      await tester.tap(find.text('Turn ON'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Command sent. Waiting for device acknowledgement...'),
        findsOneWidget,
      );
    },
  );

  testWidgets('failed send shows the failure snackbar', (tester) async {
    final notifier = _RecordingCommandNotifier(fail: true);
    await _pump(
      tester,
      _overrides(machine: _machine(), commandNotifier: notifier),
    );
    await tester.ensureVisible(find.text('Turn ON'));
    await tester.pump();
    await tester.tap(find.text('Turn ON'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Failed to send command. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('409 refusal shows the in-progress message, never raw error', (
    tester,
  ) async {
    final notifier = _RecordingCommandNotifier(failInProgress: true);
    await _pump(
      tester,
      _overrides(machine: _machine(), commandNotifier: notifier),
    );
    await tester.ensureVisible(find.text('Turn ON'));
    await tester.pump();
    await tester.tap(find.text('Turn ON'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'A command is already in progress for this machine. Please wait for it to finish.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Failed to send command. Please try again.'),
      findsNothing,
    );
  });

  testWidgets('ON and OFF controls are equal width', (tester) async {
    await _pump(tester, _overrides(machine: _machine()));
    await tester.ensureVisible(find.text('Turn ON'));
    await tester.pump();
    final onSize = tester.getSize(
      find.ancestor(
        of: find.text('Turn ON'),
        matching: find.byType(FilledButton),
      ),
    );
    final offSize = tester.getSize(
      find.ancestor(
        of: find.text('Turn OFF'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(onSize.width, closeTo(offSize.width, 0.5));
  });

  testWidgets('fresh GPS fix shows no stale warning', (tester) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        location: MachineLocation(
          machineId: 'm1',
          latitude: 18.520430,
          longitude: 73.856740,
          recordedAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      ),
    );
    expect(find.textContaining('Stale reading'), findsNothing);
    expect(find.textContaining('Updated'), findsOneWidget);
  });

  testWidgets('GPS fix older than 24h is marked stale with its exact age', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        location: MachineLocation(
          machineId: 'm1',
          latitude: 18.520430,
          longitude: 73.856740,
          recordedAt: DateTime.now().subtract(const Duration(days: 8)),
        ),
      ),
    );
    expect(find.textContaining('Stale reading'), findsOneWidget);
    // The exact age still renders — the tone never replaces information.
    expect(find.textContaining('8 d ago'), findsOneWidget);
  });

  testWidgets('tapping the location card opens the in-app map', (tester) async {
    await _pump(tester, _overrides(machine: _machine(), location: _location()));
    await tester.ensureVisible(find.textContaining('18.520430'));
    await tester.pump();
    await tester.tap(find.textContaining('18.520430'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('MAP PAGE'), findsOneWidget);
  });

  testWidgets('location pin is blue for a fresh fix', (tester) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        location: MachineLocation(
          machineId: 'm1',
          latitude: 18.520430,
          longitude: 73.856740,
          recordedAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      ),
    );
    final pin = tester
        .widgetList<MachineDetailIcon>(find.byType(MachineDetailIcon))
        .firstWhere((i) => i.asset == MachineDetailAssets.mapPin);
    expect(pin.color, const Color(0xFF2563EB));
  });

  testWidgets('location pin is amber for a stale fix, text uses legible '
      'deep warning amber', (tester) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        location: MachineLocation(
          machineId: 'm1',
          latitude: 18.520430,
          longitude: 73.856740,
          recordedAt: DateTime.now().subtract(const Duration(days: 8)),
        ),
      ),
    );
    final pin = tester
        .widgetList<MachineDetailIcon>(find.byType(MachineDetailIcon))
        .firstWhere((i) => i.asset == MachineDetailAssets.mapPin);
    expect(pin.color, const Color(0xFFF59E0B));
    final staleText = tester.widget<Text>(find.textContaining('Stale reading'));
    // Deep amber #B45309 — the app's established warning tone, legible
    // at small sizes where the spec accent #F59E0B would not be.
    expect(staleText.style?.color, const Color(0xFFB45309));
  });

  testWidgets('unknown-age fix is never presented as confirmed live', (
    tester,
  ) async {
    await _pump(
      tester,
      _overrides(
        machine: _machine(),
        // No recordedAt — malformed or legacy data.
        location: const MachineLocation(
          machineId: 'm1',
          latitude: 18.520430,
          longitude: 73.856740,
        ),
      ),
    );
    final pin = tester
        .widgetList<MachineDetailIcon>(find.byType(MachineDetailIcon))
        .firstWhere((i) => i.asset == MachineDetailAssets.mapPin);
    expect(pin.color, isNot(const Color(0xFF2563EB)));
  });
}

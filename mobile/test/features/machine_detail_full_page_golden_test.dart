// Full-page golden renders of the redesigned Machine Details screen in
// the ON and OFF states — the Phase 7 visual deliverable. The real demo
// machine cannot be turned ON for a live screenshot, so these renders
// are the honest substitute: same widgets, same providers, same data
// pipeline as production, with network/socket providers stubbed.

@Tags(<String>['golden'])
library;

import "package:dio/dio.dart";
import "package:flutter/material.dart";
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/commands/providers/command_socket_provider.dart';
import 'package:yantrago/features/machines/pages/machine_detail_page.dart';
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

import '../support/golden_fonts.dart';

Machine _machine({required bool ignitionOn}) {
  return Machine(
    id: 'm1',
    machineId: 'YG000010',
    name: 'Shubham Hedau',
    imei: '866221070994202',
    status: 'OFFLINE',
    ignitionOn: ignitionOn,
    ignitionUpdatedAt: DateTime.now(),
    isOnline: false,
    protocolType: 'CONCOX_V5',
    createdAt: DateTime(2026, 1, 1),
    batteryPct: 60,
    charging: false,
    gsmSignal: 4,
    voltage: 0,
    lastSeenAt: DateTime.now().subtract(const Duration(days: 8)),
  );
}

class _FakeCommandNotifier extends CommandNotifier {
  _FakeCommandNotifier() : super(Dio());
  @override
  Future<void> sendCommand({
    required String machineId,
    required String imei,
    required String commandType,
  }) async {}
}

class _StubTelemetrySocket extends TelemetrySocketController {
  _StubTelemetrySocket(super.ref, super.machineId) : super(autoConnect: false);
  @override
  Future<void> connect() async {}
}

class _StubCommandSocket extends CommandSocketController {
  _StubCommandSocket(super.ref, super.machineId) : super(autoConnect: false);
  @override
  Future<void> connect() async {}
}

void main() {
  Future<void> pumpPage(WidgetTester tester, bool ignitionOn) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();

    final router = GoRouter(
      initialLocation: '/app/machines/m1',
      routes: [
        GoRoute(
          path: '/app/machines/:id',
          builder: (context, state) =>
              MachineDetailPage(machineId: state.pathParameters['id']!),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          machineDetailProvider(
            'm1',
          ).overrideWith((ref) async => _machine(ignitionOn: ignitionOn)),
          machineTelemetryProvider('m1').overrideWith(
            (ref) async => Telemetry(
              machineStatus: decision(false, true),
              battery: 60,
              charging: false,
              gsmSignal: 4,
              voltage: 0,
              timestamp: DateTime.now(),
            ),
          ),
          telemetrySocketProvider(
            'm1',
          ).overrideWith((ref) => _StubTelemetrySocket(ref, 'm1')),
          machineLocationProvider('m1').overrideWith(
            (ref) async => MachineLocation(
              machineId: 'm1',
              latitude: 21.1458,
              longitude: 79.0882,
              recordedAt: DateTime.now().subtract(const Duration(days: 8)),
            ),
          ),
          machineAddressProvider('m1').overrideWith((ref) async => null),
          machineScheduleProvider('m1').overrideWith((ref) async => null),
          commandProvider.overrideWith((ref) => _FakeCommandNotifier()),
          commandSocketProvider(
            'm1',
          ).overrideWith((ref) => _StubCommandSocket(ref, 'm1')),
        ],
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pump();
    // Wait for the farm-field PNG to finish decoding — otherwise the
    // golden races the image load and captures an empty artwork slot.
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('full page — machine ON', (tester) async {
    await pumpPage(tester, true);
    await expectLater(
      find.byType(MachineDetailPage),
      matchesGoldenFile('goldens/machine_detail_page_on.png'),
    );
  });

  testWidgets('full page — machine OFF', (tester) async {
    await pumpPage(tester, false);
    await expectLater(
      find.byType(MachineDetailPage),
      matchesGoldenFile('goldens/machine_detail_page_off.png'),
    );
  });
}

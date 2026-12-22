// Golden preview of the Machine Details six-card information grid.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/features/machines/widgets/details/detail_info_grid.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

import 'status_fixture.dart';

import '../support/golden_fonts.dart';

class _StubSocket extends TelemetrySocketController {
  _StubSocket(super.ref, super.machineId) : super(autoConnect: false);
  @override
  Future<void> connect() async {}
}

void main() {
  testWidgets('golden: six information cards, mixed live states', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();
    final machine = Machine(
      id: 'm1',
      machineId: 'YG000010',
      name: 'Shubham Hedau',
      status: 'ACTIVE',
      isOnline: true,
      ignitionOn: true,
      ignitionUpdatedAt: DateTime.now(),
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          machineTelemetryProvider('m1').overrideWith(
            (ref) async => Telemetry(
              machineStatus: decision(false, true),
              battery: 60,
              charging: true,
              gsmSignal: 4,
              voltage: 12.6,
              timestamp: DateTime.now(),
            ),
          ),
          telemetrySocketProvider(
            'm1',
          ).overrideWith((ref) => _StubSocket(ref, 'm1')),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: MachineDetailInfoGrid(machine: machine),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/machine_detail_info_grid.png'),
    );
  }, tags: 'golden');
}

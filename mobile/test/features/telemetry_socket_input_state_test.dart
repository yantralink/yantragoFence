// Socket-merge tests for the input-driven states (charging / fence fault).
//
// Verifies the last-write-wins merge of inputChargingState and
// fenceFaultActive in TelemetrySocketController — including the critical
// partial-payload case: transition broadcasts carry ONLY input fields and
// must never wipe accumulated measurement fields.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:stomp_dart_client/stomp_frame.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/models/machine.dart';

void main() {
  group('TelemetrySocketController input-state merge', () {
    late ProviderContainer container;
    late TelemetrySocketController socket;
    var detailReads = 0;
    var listReads = 0;

    setUp(() async {
      detailReads = 0;
      listReads = 0;
      final machine = Machine(
        id: 'm1',
        machineId: 'YG1',
        name: 'Fence',
        status: 'ACTIVE',
        isOnline: true,
        createdAt: DateTime(2026),
      );
      container = ProviderContainer(
        overrides: [
          machineDetailProvider('m1').overrideWith((ref) async {
            detailReads++;
            return machine;
          }),
          machineListProvider.overrideWith((ref) async {
            listReads++;
            return [machine];
          }),
          telemetrySocketProvider('m1').overrideWith(
            (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(telemetrySocketProvider('m1'), (_, __) {});
      socket = container.read(telemetrySocketProvider('m1').notifier);
    });

    void frame(String body) => socket.handleTelemetryFrame(
      StompFrame(command: 'MESSAGE', headers: {}, body: body),
    );

    test(
      'transition broadcast sets input state without wiping measurements',
      () {
        frame('{"machineId":"m1","voltage":12.4,"battery":80,"gsmSignal":3}');
        frame('{"machineId":"m1","inputChargingState":"ON"}');

        final state = container.read(telemetrySocketProvider('m1'));
        expect(state?.inputChargingState, 'ON');
        // Measurement fields survive the partial broadcast.
        expect(state?.voltage, 12.4);
        expect(state?.battery, 80);
        expect(state?.gsmSignal, 3);
      },
    );

    test('fenceFaultActive false is a real value — it overrides true', () {
      frame('{"machineId":"m1","fenceFaultActive":true}');
      expect(
        container.read(telemetrySocketProvider('m1'))?.fenceFaultActive,
        isTrue,
      );

      frame('{"machineId":"m1","fenceFaultActive":false}');
      // Critical last-write-wins case: explicit false must NOT be treated
      // as "no data" — the cleared fault depends on it.
      expect(
        container.read(telemetrySocketProvider('m1'))?.fenceFaultActive,
        isFalse,
      );
    });

    test('frames without input fields preserve the accumulated input state', () {
      frame(
        '{"machineId":"m1","inputChargingState":"OFF","fenceFaultActive":true}',
      );
      frame('{"machineId":"m1","voltage":12.1}');

      final state = container.read(telemetrySocketProvider('m1'));
      expect(state?.inputChargingState, 'OFF');
      expect(state?.fenceFaultActive, isTrue);
      expect(state?.voltage, 12.1);
    });

    test(
      'input-state transitions do not refresh machine detail or list',
      () async {
        await container.read(machineDetailProvider('m1').future);
        await container.read(machineListProvider.future);
        final detailBefore = detailReads;
        final listBefore = listReads;

        frame('{"machineId":"m1","inputChargingState":"ON"}');
        frame('{"machineId":"m1","fenceFaultActive":true}');

        // The machine list and detail record carry no input-state fields —
        // refreshing them would be pure waste (same discipline as GPS frames).
        expect(detailReads, detailBefore);
        expect(listReads, listBefore);
      },
    );
  });
}

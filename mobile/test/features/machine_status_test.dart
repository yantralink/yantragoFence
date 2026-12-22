import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stomp_dart_client/stomp_frame.dart';
import 'package:yantrago/features/machines/providers/effective_telemetry.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/models/telemetry.dart';

import 'status_fixture.dart';

void main() {
  Map<String, Object> snapshot(int revision, String fault, String charging) => {
    'revision': revision,
    'rulesVersion': 0,
    'fenceFault': fault,
    'charging': charging,
    'evaluatedAt': '2026-12-22T12:00:00Z',
    'validUntil': '2026-12-22T12:15:00Z',
  };

  test('legacy decision remains separate from raw charging and battery', () {
    final frame = Telemetry.fromJson({
      'machineStatus': snapshot(1, 'OFF', 'ON'),
      'batteryPct': 40,
      'charging': false,
    });
    expect(frame.charging, isFalse);
    expect(frame.machineStatus!.charging, isTrue);
    expect(frame.machineStatus!.fenceFault, isFalse);
    expect(frame.machineStatus!.rulesVersion, 0);
    expect(frame.machineStatus!.validUntil, DateTime.utc(2026, 12, 22, 12, 15));
    expect(Telemetry.fromJson({'battery': 0}).machineStatus, isNull);
    expect(
      MachineStatusSnapshot.parse(
        snapshot(2, 'INVALID', 'UNKNOWN'),
      )!.fenceFault,
      isNull,
    );
  });

  test(
    'higher revision wins even without raw timestamp or fresh raw fields',
    () {
      final rest = Telemetry(
        machineStatus: decision(true, true),
        voltage: 12.0,
      );
      final live = Telemetry(machineStatus: decision(null, false, revision: 2));
      final result = mergeLiveTelemetry(rest: rest, live: live);
      expect(result.machineStatus!.fenceFault, isNull);
      expect(result.machineStatus!.charging, isFalse);
      expect(result.voltage, 12.0);
    },
  );

  test('reassignment resets revision and isolates previous measurements', () {
    final old = Telemetry(
      deviceId: 'old',
      machineStatus: decision(true, true, revision: 45),
      voltage: 12.6,
    );
    final next = Telemetry(
      deviceId: 'new',
      machineStatus: decision(null, null, boundAt: DateTime.utc(2026)),
    );
    for (final result in [
      mergeLiveTelemetry(rest: old, live: next),
      mergeLiveTelemetry(rest: next, live: old),
    ]) {
      expect(result.deviceId, 'new');
      expect(result.voltage, isNull);
      expect(result.machineStatus!.revision, 1);
    }
  });

  test(
    'partial frames retain status; stale frames cannot undo UNKNOWN; reconnect refreshes once',
    () async {
      var reads = 0;
      final socket = telemetrySocketProvider('m1');
      final rest = machineTelemetryProvider('m1');
      final container = ProviderContainer(
        overrides: [
          socket.overrideWith(
            (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
          ),
          rest.overrideWith((ref) async {
            reads++;
            return Telemetry.empty;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(socket, (_, __) {});
      container.listen(rest, (_, __) {});
      final controller = container.read(socket.notifier);
      controller.onSubscribed();
      await container.read(rest.future);
      void send(Map<String, Object> fields) => controller.handleTelemetryFrame(
        StompFrame(
          command: 'MESSAGE',
          headers: {},
          body: jsonEncode({'machineId': 'm1', 'deviceId': 'd1', ...fields}),
        ),
      );
      send({'machineStatus': snapshot(4, 'ON', 'ON')});
      send({'voltage': 12.0});
      expect(container.read(socket)!.machineStatus!.charging, isTrue);
      final received = container.read(socket)!.receivedAt;
      send({'machineStatus': snapshot(5, 'UNKNOWN', 'UNKNOWN')});
      send({'machineStatus': snapshot(4, 'ON', 'ON')});
      expect(container.read(socket)!.receivedAt, received);
      expect(container.read(socket)!.machineStatus!.fenceFault, isNull);
      expect(container.read(socket)!.machineStatus!.revision, 5);
      expect(reads, 2);
      controller.onSubscribed();
      await container.read(rest.future);
      expect(reads, 3);
    },
  );
  test('voltage-only frames do not refresh an expired ACC observation', () {
    final socket = telemetrySocketProvider('m1');
    final container = ProviderContainer(
      overrides: [
        socket.overrideWith(
          (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(socket, (_, __) {});
    final controller = container.read(socket.notifier);
    void send(Map<String, Object> fields) => controller.handleTelemetryFrame(
      StompFrame(
        command: 'MESSAGE',
        headers: {},
        body: jsonEncode({'machineId': 'm1', 'deviceId': 'd1', ...fields}),
      ),
    );
    final accAt = DateTime.now().subtract(
      kAccFreshnessWindow + const Duration(minutes: 1),
    );
    send({'ignitionOn': true, 'timestamp': accAt.toUtc().toIso8601String()});
    send({
      'voltage': 12.0,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    });
    final live = container.read(socket)!;
    expect(
      live.ignitionUpdatedAt!.microsecondsSinceEpoch,
      accAt.microsecondsSinceEpoch,
    );
    expect(live.timestamp!.isAfter(accAt), isTrue);
    final merged = mergeLiveTelemetry(rest: Telemetry.empty, live: live);
    expect(merged.ignitionOn, isNull);
    expect(merged.voltage, 12.0);
  });

  test('an older ACC report cannot replace a newer socket observation', () {
    final socket = telemetrySocketProvider('m1');
    final container = ProviderContainer(
      overrides: [
        socket.overrideWith(
          (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(socket, (_, __) {});
    final controller = container.read(socket.notifier);
    final newest = DateTime.now().subtract(const Duration(minutes: 1));
    final older = newest.subtract(const Duration(minutes: 1));
    void acc(bool value, DateTime at) => controller.handleTelemetryFrame(
      StompFrame(
        command: 'MESSAGE',
        headers: {},
        body: jsonEncode({
          'machineId': 'm1',
          'deviceId': 'd1',
          'ignitionOn': value,
          'timestamp': at.toUtc().toIso8601String(),
        }),
      ),
    );
    acc(true, newest);
    acc(false, older);
    expect(container.read(socket)!.ignitionOn, isTrue);
    expect(
      container.read(socket)!.ignitionUpdatedAt!.microsecondsSinceEpoch,
      newest.microsecondsSinceEpoch,
    );
  });
  test(
    'an unordered replacement binding refreshes REST without keeping old measurements',
    () async {
      var reads = 0;
      final socket = telemetrySocketProvider('m1');
      final rest = machineTelemetryProvider('m1');
      final container = ProviderContainer(
        overrides: [
          socket.overrideWith(
            (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
          ),
          rest.overrideWith((ref) async {
            reads++;
            return Telemetry.empty;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(socket, (_, __) {});
      container.listen(rest, (_, __) {});
      await container.read(rest.future);
      final controller = container.read(socket.notifier);
      void send(Map<String, Object?> fields) => controller.handleTelemetryFrame(
        StompFrame(
          command: 'MESSAGE',
          headers: {},
          body: jsonEncode({'machineId': 'm1', ...fields}),
        ),
      );
      send({
        'deviceId': 'old',
        'voltage': 11.0,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'machineStatus': {
          ...snapshot(1, 'OFF', 'OFF'),
          'boundAt': DateTime.utc(2026).toIso8601String(),
        },
      });
      expect(container.read(socket)!.voltage, 11.0);
      send({
        'deviceId': 'new',
        'voltage': 12.0,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      await container.read(rest.future);
      expect(container.read(socket)!.deviceId, 'new');
      expect(container.read(socket)!.voltage, 12.0);
      expect(container.read(socket)!.machineStatus, isNull);
      expect(reads, 2);
    },
  );
  test('raw voltage and battery observations keep independent ordering', () {
    final socket = telemetrySocketProvider('m1');
    final container = ProviderContainer(
      overrides: [
        socket.overrideWith(
          (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(socket, (_, __) {});
    final controller = container.read(socket.notifier);
    void send(Map<String, Object> fields) => controller.handleTelemetryFrame(
      StompFrame(
        command: 'MESSAGE',
        headers: {},
        body: jsonEncode({'machineId': 'm1', 'deviceId': 'd1', ...fields}),
      ),
    );
    final batteryAt = DateTime.now().subtract(const Duration(minutes: 2));
    final voltageAt = DateTime.now().subtract(const Duration(minutes: 1));
    send({'battery': 20, 'timestamp': batteryAt.toUtc().toIso8601String()});
    send({'voltage': 12.0, 'timestamp': voltageAt.toUtc().toIso8601String()});
    send({
      'battery': 40,
      'timestamp': batteryAt
          .subtract(const Duration(minutes: 1))
          .toUtc()
          .toIso8601String(),
    });
    send({
      'voltage': 11.0,
      'timestamp': voltageAt
          .subtract(const Duration(minutes: 1))
          .toUtc()
          .toIso8601String(),
    });
    final live = container.read(socket)!;
    expect(live.battery, 20);
    expect(live.voltage, 12.0);
    expect(
      live.batteryUpdatedAt!.microsecondsSinceEpoch,
      batteryAt.microsecondsSinceEpoch,
    );
    expect(
      live.voltageUpdatedAt!.microsecondsSinceEpoch,
      voltageAt.microsecondsSinceEpoch,
    );
    expect(
      live.timestamp!.microsecondsSinceEpoch,
      voltageAt.microsecondsSinceEpoch,
    );
  });
}

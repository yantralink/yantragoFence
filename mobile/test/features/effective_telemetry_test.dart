import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/features/machines/providers/effective_telemetry.dart';
import 'package:yantrago/models/telemetry.dart';

Telemetry _rest({
  bool? ignitionOn,
  DateTime? ignitionUpdatedAt,
  DateTime? timestamp,
}) => Telemetry(
  ignitionOn: ignitionOn,
  ignitionUpdatedAt: ignitionUpdatedAt,
  timestamp: timestamp ?? DateTime.now(),
);

Telemetry _live({bool? ignitionOn}) => Telemetry(
  ignitionOn: ignitionOn,
  timestamp: DateTime.now(),
  receivedAt: DateTime.now(),
);

void main() {
  group('mergeLiveTelemetry ACC freshness', () {
    test('fresh REST ignition survives the merge without a live frame', () {
      final merged = mergeLiveTelemetry(
        rest: _rest(ignitionOn: true, ignitionUpdatedAt: DateTime.now()),
      );
      expect(merged.ignitionOn, isTrue);
    });

    test('stale REST ignition is dropped without a live frame', () {
      final stale = DateTime.now().subtract(
        kAccFreshnessWindow + const Duration(minutes: 1),
      );
      final merged = mergeLiveTelemetry(
        rest: _rest(ignitionOn: true, ignitionUpdatedAt: stale),
      );
      expect(merged.ignitionOn, isNull);
    });

    test('REST ignition without a timestamp is dropped', () {
      final merged = mergeLiveTelemetry(rest: _rest(ignitionOn: true));
      expect(merged.ignitionOn, isNull);
    });

    test('a live ACC report overrides a stale REST value', () {
      final stale = DateTime.now().subtract(
        kAccFreshnessWindow + const Duration(minutes: 1),
      );
      final merged = mergeLiveTelemetry(
        rest: _rest(ignitionOn: false, ignitionUpdatedAt: stale),
        live: _live(ignitionOn: true),
      );
      expect(merged.ignitionOn, isTrue);
    });

    test(
      'a live frame without ACC falls back to fresh but not stale REST ACC',
      () {
        final fresh = mergeLiveTelemetry(
          rest: _rest(ignitionOn: false, ignitionUpdatedAt: DateTime.now()),
          live: _live(),
        );
        expect(fresh.ignitionOn, isFalse);

        final stale = DateTime.now().subtract(
          kAccFreshnessWindow + const Duration(minutes: 1),
        );
        final dropped = mergeLiveTelemetry(
          rest: _rest(ignitionOn: false, ignitionUpdatedAt: stale),
          live: _live(),
        );
        expect(dropped.ignitionOn, isNull);
      },
    );

    test('dropping stale ACC leaves the other REST fields untouched', () {
      final rest = Telemetry(
        voltage: 12.6,
        battery: 60,
        gsmSignal: 4,
        charging: true,
        ignitionOn: true,
        timestamp: DateTime.now(),
      );
      final merged = mergeLiveTelemetry(rest: rest);
      expect(merged.ignitionOn, isNull);
      expect(merged.voltage, 12.6);
      expect(merged.battery, 60);
      expect(merged.gsmSignal, 4);
      expect(merged.charging, isTrue);
    });
  });
  group('mergeLiveTelemetry input states', () {
    test('REST input states survive the merge without a live frame', () {
      final merged = mergeLiveTelemetry(
        rest: Telemetry(
          inputChargingState: 'ON',
          fenceFaultActive: true,
          timestamp: DateTime.now(),
        ),
      );
      expect(merged.inputChargingState, 'ON');
      expect(merged.fenceFaultActive, isTrue);
    });

    test('a live transition overrides the REST snapshot last-write-wins', () {
      final merged = mergeLiveTelemetry(
        rest: Telemetry(
          inputChargingState: 'OFF',
          fenceFaultActive: false,
          timestamp: DateTime.now(),
        ),
        live: Telemetry(
          inputChargingState: 'ON',
          fenceFaultActive: true,
          timestamp: DateTime.now(),
          receivedAt: DateTime.now(),
        ),
      );
      expect(merged.inputChargingState, 'ON');
      expect(merged.fenceFaultActive, isTrue);
    });

    test('a live frame without input fields keeps the REST values', () {
      final merged = mergeLiveTelemetry(
        rest: Telemetry(
          inputChargingState: 'OFF',
          fenceFaultActive: true,
          timestamp: DateTime.now(),
        ),
        live: Telemetry(
          voltage: 12.4,
          timestamp: DateTime.now(),
          receivedAt: DateTime.now(),
        ),
      );
      expect(merged.inputChargingState, 'OFF');
      expect(merged.fenceFaultActive, isTrue);
    });

    test('null REST input fields stay null — never fabricated', () {
      final merged = mergeLiveTelemetry(
        rest: Telemetry(timestamp: DateTime.now()),
      );
      expect(merged.inputChargingState, isNull);
      expect(merged.fenceFaultActive, isNull);
    });
  });
}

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

Telemetry _live({bool? ignitionOn}) {
  final at = DateTime.now();
  return Telemetry(
    ignitionOn: ignitionOn,
    ignitionUpdatedAt: ignitionOn == null ? null : at,
    timestamp: at,
    receivedAt: at,
  );
}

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

    test(
      'raw live fields are ordered independently against REST observations',
      () {
        final now = DateTime.now();
        final merged = mergeLiveTelemetry(
          rest: Telemetry(
            battery: 100,
            batteryUpdatedAt: now.subtract(const Duration(minutes: 1)),
            voltage: 11.0,
            voltageUpdatedAt: now.subtract(const Duration(minutes: 10)),
            timestamp: now,
          ),
          live: Telemetry(
            battery: 20,
            batteryUpdatedAt: now.subtract(const Duration(minutes: 2)),
            voltage: 12.0,
            voltageUpdatedAt: now,
            timestamp: now,
            receivedAt: now,
          ),
        );
        expect(merged.battery, 100);
        expect(merged.voltage, 12.0);
      },
    );
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

/// Shared REST + live-socket telemetry merge.
///
/// The Machine Details hero and the information grid must read the same
/// effective telemetry so they can never disagree: the REST snapshot is
/// the base, live frames override individual fields only when they are
/// fresh (received within 5 minutes) and not older than the REST
/// measurement. Missing values stay null — never fabricated.

/// Effective telemetry for a machine: REST snapshot merged with fresh
/// live frames. [telemetryAsync] is the `machineTelemetryProvider` value,
/// [liveTelemetry] the `telemetrySocketProvider` value — callers watch
/// both so every frame rebuilds with the latest merge.
Telemetry effectiveTelemetry({
  required Machine machine,
  required AsyncValue<Telemetry> telemetryAsync,
  required Telemetry? liveTelemetry,
}) {
  final rest = telemetryAsync.when(
    data: (t) => t,
    loading: () => Telemetry(
      battery: machine.batteryPct,
      charging: machine.charging,
      gsmSignal: machine.gsmSignal,
      voltage: machine.voltage,
      ignitionOn: machine.ignitionOn,
      ignitionUpdatedAt: machine.ignitionUpdatedAt,
    ),
    error: (_, __) => Telemetry(
      battery: machine.batteryPct,
      charging: machine.charging,
      gsmSignal: machine.gsmSignal,
      voltage: machine.voltage,
      ignitionOn: machine.ignitionOn,
      ignitionUpdatedAt: machine.ignitionUpdatedAt,
    ),
  );
  return mergeLiveTelemetry(rest: rest, live: liveTelemetry);
}

/// Merges a live frame over the REST snapshot field by field. Live wins
/// per field only when the frame is usable; null live fields never
/// erase a REST value. REST-sourced ACC is dropped when stale (older
/// than [kAccFreshnessWindow] or never timestamped) so consumers never
/// mistake a dead device's last state for a current one; live-sourced
/// ACC is fresh by definition (the usability guard).
Telemetry mergeLiveTelemetry({required Telemetry rest, Telemetry? live}) {
  final freshLive = isLiveTelemetryUsable(live, rest) ? live : null;
  final freshRestIgnition = isAccFresh(rest.ignitionUpdatedAt)
      ? rest.ignitionOn
      : null;
  if (freshLive == null) {
    return freshRestIgnition == rest.ignitionOn
        ? rest
        : Telemetry(
            id: rest.id,
            deviceId: rest.deviceId,
            imei: rest.imei,
            voltage: rest.voltage,
            battery: rest.battery,
            gsmSignal: rest.gsmSignal,
            charging: rest.charging,
            ignitionOn: freshRestIgnition,
            ignitionUpdatedAt: rest.ignitionUpdatedAt,
            timestamp: rest.timestamp,
            receivedAt: rest.receivedAt,
            inputChargingState: rest.inputChargingState,
            fenceFaultActive: rest.fenceFaultActive,
          );
  }
  return Telemetry(
    id: freshLive.id ?? rest.id,
    deviceId: freshLive.deviceId ?? rest.deviceId,
    imei: freshLive.imei ?? rest.imei,
    voltage: freshLive.voltage ?? rest.voltage,
    battery: freshLive.battery ?? rest.battery,
    gsmSignal: freshLive.gsmSignal ?? rest.gsmSignal,
    charging: freshLive.charging ?? rest.charging,
    ignitionOn: freshLive.ignitionOn ?? freshRestIgnition,
    ignitionUpdatedAt: freshLive.ignitionOn != null
        ? (freshLive.timestamp ?? rest.ignitionUpdatedAt)
        : rest.ignitionUpdatedAt,
    timestamp: freshLive.timestamp ?? rest.timestamp,
    // Input states merge last-write-wins (never by timestamp — the frame
    // types use different clock domains; see FENCE_FAULT_AC_INPUT_DESIGN).
    // The REST snapshot is server truth, so it is the correct base.
    inputChargingState: freshLive.inputChargingState ?? rest.inputChargingState,
    fenceFaultActive: freshLive.fenceFaultActive ?? rest.fenceFaultActive,
    receivedAt: freshLive.receivedAt,
  );
}

/// Live telemetry usability guard: a live frame is used only when it was
/// received within the last 5 minutes AND its measurement timestamp is
/// not older than the REST snapshot's.
bool isLiveTelemetryUsable(Telemetry? live, Telemetry rest) {
  if (live == null) return false;
  final receivedAt = live.receivedAt;
  if (receivedAt == null) return false;
  if (DateTime.now().difference(receivedAt).inMinutes >= 5) return false;
  final liveTs = live.timestamp;
  final restTs = rest.timestamp;
  if (liveTs == null || restTs == null) return true;
  return !liveTs.isBefore(restTs);
}

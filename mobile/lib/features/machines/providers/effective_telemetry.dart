import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

/// Expire cached decisions even if the socket goes silent. No HTTP polling.
final statusFreshProvider = Provider.autoDispose.family<bool, DateTime>((
  ref,
  deadline,
) {
  final remaining = deadline.difference(DateTime.now());
  if (remaining <= Duration.zero) return false;
  final timer = Timer(remaining, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return true;
});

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
/// mistake a dead device's last state for a current one. Live ACC and raw
/// measurements are ordered by their independent observation times.
Telemetry mergeLiveTelemetry({required Telemetry rest, Telemetry? live}) {
  if (live != null && rest.differentBinding(live)) {
    if (live.newerBindingThan(rest)) {
      rest = Telemetry.empty;
    } else {
      live = null;
    }
  }
  final decision = rest.mergedStatus(live);
  final freshLive = isLiveTelemetryUsable(live, rest) ? live : null;
  final freshRestIgnition = isAccFresh(rest.ignitionUpdatedAt)
      ? rest.ignitionOn
      : null;
  final freshLiveIgnition =
      freshLive != null && isAccFresh(freshLive.ignitionUpdatedAt)
      ? freshLive.ignitionOn
      : null;
  final liveAccNewer =
      freshLiveIgnition != null &&
      (rest.ignitionUpdatedAt == null ||
          freshLive!.ignitionUpdatedAt == null ||
          !freshLive.ignitionUpdatedAt!.isBefore(rest.ignitionUpdatedAt!));
  if (freshLive == null) {
    return freshRestIgnition == rest.ignitionOn &&
            decision == rest.machineStatus
        ? rest
        : Telemetry(
            id: rest.id,
            deviceId: rest.deviceId ?? live?.deviceId,
            machineStatus: decision,
            imei: rest.imei,
            voltage: rest.voltage,
            battery: rest.battery,
            gsmSignal: rest.gsmSignal,
            charging: rest.charging,
            batteryUpdatedAt: rest.batteryUpdatedAt,
            voltageUpdatedAt: rest.voltageUpdatedAt,
            chargingUpdatedAt: rest.chargingUpdatedAt,
            gsmUpdatedAt: rest.gsmUpdatedAt,
            ignitionOn: freshRestIgnition,
            ignitionUpdatedAt: rest.ignitionUpdatedAt,
            timestamp: rest.timestamp,
            receivedAt: rest.receivedAt,
          );
  }
  final usableLive = freshLive;
  bool liveFieldNewer(DateTime? exactLive, DateTime? exactRest) {
    final liveAt = exactLive ?? usableLive.timestamp;
    final restAt = exactRest ?? rest.timestamp;
    return liveAt != null && (restAt == null || !liveAt.isBefore(restAt));
  }

  final useLiveVoltage =
      freshLive.voltage != null &&
      liveFieldNewer(freshLive.voltageUpdatedAt, rest.voltageUpdatedAt);
  final useLiveBattery =
      freshLive.battery != null &&
      liveFieldNewer(freshLive.batteryUpdatedAt, rest.batteryUpdatedAt);
  final useLiveGsm =
      freshLive.gsmSignal != null &&
      liveFieldNewer(freshLive.gsmUpdatedAt, rest.gsmUpdatedAt);
  final useLiveCharging =
      freshLive.charging != null &&
      liveFieldNewer(freshLive.chargingUpdatedAt, rest.chargingUpdatedAt);
  return Telemetry(
    machineStatus: decision,
    id: usableLive.id ?? rest.id,
    deviceId: usableLive.deviceId ?? rest.deviceId,
    imei: usableLive.imei ?? rest.imei,
    voltage: useLiveVoltage ? usableLive.voltage : rest.voltage,
    voltageUpdatedAt: useLiveVoltage
        ? usableLive.voltageUpdatedAt ?? usableLive.timestamp
        : rest.voltageUpdatedAt,
    battery: useLiveBattery ? usableLive.battery : rest.battery,
    batteryUpdatedAt: useLiveBattery
        ? usableLive.batteryUpdatedAt ?? usableLive.timestamp
        : rest.batteryUpdatedAt,
    gsmSignal: useLiveGsm ? usableLive.gsmSignal : rest.gsmSignal,
    gsmUpdatedAt: useLiveGsm
        ? usableLive.gsmUpdatedAt ?? usableLive.timestamp
        : rest.gsmUpdatedAt,
    charging: useLiveCharging ? usableLive.charging : rest.charging,
    chargingUpdatedAt: useLiveCharging
        ? usableLive.chargingUpdatedAt ?? usableLive.timestamp
        : rest.chargingUpdatedAt,
    ignitionOn: liveAccNewer ? freshLiveIgnition : freshRestIgnition,
    ignitionUpdatedAt: liveAccNewer
        ? usableLive.ignitionUpdatedAt
        : rest.ignitionUpdatedAt,
    timestamp: usableLive.timestamp ?? rest.timestamp,
    receivedAt: usableLive.receivedAt,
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

import '../core/utils/date_utils.dart';

/// How long a device-reported ACC value is trusted before the status
/// becomes "unknown". Measured fleet cadence: the slowest heartbeat
/// carrying ACC is 5 minutes, so 3 × 5 minutes covers two missed
/// reports before the value is discarded.
const kAccFreshnessWindow = Duration(minutes: 15);

/// Whether a device-reported ACC timestamp is still trustworthy.
/// Null means the device never timestamped an ACC report (e.g. rows
/// from before the V61 migration) — not fresh.
bool isAccFresh(DateTime? ignitionUpdatedAt) {
  if (ignitionUpdatedAt == null) return false;
  return DateTime.now().difference(ignitionUpdatedAt) <= kAccFreshnessWindow;
}

/// A complete server decision. A null bulb is UNKNOWN, not an omitted patch.
class MachineStatusSnapshot {
  final bool? fenceFault;
  final bool? charging;
  final int revision;
  final int rulesVersion;
  final DateTime? evaluatedAt;
  final DateTime? validUntil;
  final DateTime? boundAt;
  final int? validForMs;
  final DateTime? clientValidUntil;

  const MachineStatusSnapshot({
    required this.fenceFault,
    required this.charging,
    required this.revision,
    required this.rulesVersion,
    required this.validUntil,
    this.evaluatedAt,
    this.boundAt,
    this.validForMs,
    this.clientValidUntil,
  });

  static MachineStatusSnapshot? parse(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final revision = data['revision'];
    final version = data['rulesVersion'];
    if (revision is! int || revision < 0 || version is! int || version < 0) {
      return null;
    }
    bool? bulb(Object? value) => switch (value) {
      'ON' => true,
      'OFF' => false,
      _ => null,
    };
    DateTime? instant(Object? value) =>
        value is String ? DateTime.tryParse(value)?.toUtc() : null;
    final validFor = data['validForMs'];
    final remaining = validFor is num && validFor >= 0
        ? validFor.round()
        : null;
    return MachineStatusSnapshot(
      fenceFault: bulb(data['fenceFault']),
      charging: bulb(data['charging']),
      revision: revision,
      rulesVersion: version,
      evaluatedAt: instant(data['evaluatedAt']),
      validUntil: instant(data['validUntil']),
      boundAt: instant(data['boundAt']),
      validForMs: remaining,
      clientValidUntil: remaining == null
          ? null
          : DateTime.now().add(Duration(milliseconds: remaining)),
    );
  }
}

/// Telemetry model — device telemetry reading.
///
/// Maps the backend `TelemetryLatestDto` response from
/// GET /api/v1/machines/{id}/telemetry/latest.
///
/// Per BR05 protocol:
/// - battery: approximate 0–100 from the 7-level voltage enum
/// - charging: Terminal Info Bit2 (true = external power connected)
/// - gsmSignal: 0–4 from the GSM signal level byte
/// - voltage: external power voltage in volts from 0x94 info packet (type 0x00)
class Telemetry {
  final MachineStatusSnapshot? machineStatus;
  final String? id;
  final String? deviceId;
  final String? imei;
  final double? voltage;
  final int? battery;
  final int? gsmSignal;
  final bool? charging;
  final bool? ignitionOn; // true = ACC high (engine on), null = unknown
  final DateTime? batteryUpdatedAt;
  final DateTime? voltageUpdatedAt;
  final DateTime? chargingUpdatedAt;
  final DateTime? gsmUpdatedAt;

  /// When the device last reported ACC (V61, REST snapshots only — live
  /// socket state carries the newest accepted ACC measurement time).
  /// Drives the ACC staleness check.
  final DateTime? ignitionUpdatedAt;
  final DateTime? timestamp;

  /// Client-side receipt time for frames pushed over the telemetry socket.
  /// Null for REST snapshots — used by the grid's freshness guard to drop
  /// stale live frames after a dead/reconnecting socket.
  final DateTime? receivedAt;

  const Telemetry({
    this.machineStatus,
    this.id,
    this.deviceId,
    this.imei,
    this.voltage,
    this.battery,
    this.gsmSignal,
    this.charging,
    this.ignitionOn,
    this.batteryUpdatedAt,
    this.voltageUpdatedAt,
    this.chargingUpdatedAt,
    this.gsmUpdatedAt,
    this.ignitionUpdatedAt,
    this.timestamp,
    this.receivedAt,
  });

  /// Creates a Telemetry from the backend TelemetryLatestDto JSON.
  /// Fields are null when no heartbeat/alarm packet has been received yet.
  factory Telemetry.fromJson(Map<String, dynamic> json) {
    return Telemetry(
      machineStatus: MachineStatusSnapshot.parse(json['machineStatus']),
      id: json['id'] as String?,
      deviceId: json['deviceId'] as String?,
      imei: json['imei'] as String?,
      voltage: (json['voltage'] as num?)?.toDouble(),
      // Backend sends batteryPct as a Double; convert to int for the UI widget
      battery:
          (json['batteryPct'] as num?)?.toInt() ??
          (json['battery'] as num?)?.toInt(),
      gsmSignal: (json['gsmSignal'] as num?)?.toInt(),
      charging: json['charging'] as bool?,
      ignitionOn: json['ignitionOn'] as bool?,
      batteryUpdatedAt: AppDateUtils.parse(
        json['batteryObservedAt'] as String?,
      ),
      voltageUpdatedAt: AppDateUtils.parse(
        json['voltageObservedAt'] as String?,
      ),
      chargingUpdatedAt: AppDateUtils.parse(
        json['chargingObservedAt'] as String?,
      ),
      gsmUpdatedAt: AppDateUtils.parse(json['gsmObservedAt'] as String?),
      ignitionUpdatedAt: AppDateUtils.parse(
        json['ignitionUpdatedAt'] as String?,
      ),
      timestamp:
          AppDateUtils.parse(json['lastTelemetryAt'] as String?) ??
          AppDateUtils.parse(json['timestamp'] as String?),
    );
  }

  /// Empty telemetry (all fields null) for "no data" state.
  static const Telemetry empty = Telemetry();

  bool differentBinding(Telemetry other) {
    if (deviceId != null &&
        other.deviceId != null &&
        deviceId != other.deviceId) {
      return true;
    }
    return machineStatus != null &&
        other.machineStatus != null &&
        machineStatus!.boundAt != other.machineStatus!.boundAt;
  }

  /// A new binding starts its own revision sequence. Never order decisions
  /// by the device's measurement clock, which can lag a configuration change.
  bool newerBindingThan(Telemetry other) {
    final bound = machineStatus?.boundAt;
    final previous = other.machineStatus?.boundAt;
    return bound != null && (previous == null || bound.isAfter(previous));
  }

  MachineStatusSnapshot? mergedStatus(Telemetry? incoming) {
    if (incoming == null) return machineStatus;
    if (differentBinding(incoming)) {
      return incoming.newerBindingThan(this)
          ? incoming.machineStatus
          : machineStatus;
    }
    final next = incoming.machineStatus;
    if (next == null || (machineStatus?.revision ?? -1) >= next.revision) {
      return machineStatus;
    }
    return next;
  }
}

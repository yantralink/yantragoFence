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
  final String? id;
  final String? deviceId;
  final String? imei;
  final double? voltage;
  final int? battery;
  final int? gsmSignal;
  final bool? charging;
  final bool? ignitionOn; // true = ACC high (engine on), null = unknown

  /// AC-input charging state from the backend input-state machine:
  /// 'ON' / 'OFF' / 'UNKNOWN'. Null when the device has never reported an
  /// AC edge (absent from REST JSON — Jackson non_null — and absent from
  /// live frames that carry no input-state change).
  final String? inputChargingState;

  /// Fence-fault episode state from the backend pulse-timeout machine.
  /// Null means no data yet — never interpret as healthy.
  final bool? fenceFaultActive;

  /// When the device last reported ACC (V61, REST snapshots only — live
  /// socket frames do not carry it; a usable live frame is fresh by
  /// definition). Drives the ACC staleness check.
  final DateTime? ignitionUpdatedAt;
  final DateTime? timestamp;

  /// Client-side receipt time for frames pushed over the telemetry socket.
  /// Null for REST snapshots — used by the grid's freshness guard to drop
  /// stale live frames after a dead/reconnecting socket.
  final DateTime? receivedAt;

  const Telemetry({
    this.id,
    this.deviceId,
    this.imei,
    this.voltage,
    this.battery,
    this.gsmSignal,
    this.charging,
    this.ignitionOn,
    this.ignitionUpdatedAt,
    this.timestamp,
    this.receivedAt,
    this.inputChargingState,
    this.fenceFaultActive,
  });

  /// Creates a Telemetry from the backend TelemetryLatestDto JSON.
  /// Fields are null when no heartbeat/alarm packet has been received yet.
  factory Telemetry.fromJson(Map<String, dynamic> json) {
    return Telemetry(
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
      ignitionUpdatedAt: AppDateUtils.parse(
        json['ignitionUpdatedAt'] as String?,
      ),
      timestamp:
          AppDateUtils.parse(json['lastTelemetryAt'] as String?) ??
          AppDateUtils.parse(json['timestamp'] as String?),
      inputChargingState: json['inputChargingState'] as String?,
      fenceFaultActive: json['fenceFaultActive'] as bool?,
    );
  }

  /// Empty telemetry (all fields null) for "no data" state.
  static const Telemetry empty = Telemetry();
}

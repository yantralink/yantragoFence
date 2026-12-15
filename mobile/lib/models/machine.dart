import '../core/utils/date_utils.dart';

/// Machine model — represents a fencing machine.
class Machine {
  final String id;
  final String machineId;
  final String? organizationId;
  final String? customerId;
  final String name;
  final String? model;
  final String? serialNumber;
  final String status;
  final bool isOnline;
  final String? imei;
  final String? simNumber;
  final DateTime? simExpiryDate;
  final String? protocolType;
  final String? firmwareVersion;
  final String? customerName;
  final DateTime? lastSeenAt;
  final DateTime createdAt;
  final DateTime? updatedAt;
  // Latest telemetry state (from devices table — V33/V35 migrations)
  final int? batteryPct;
  final bool? charging;
  final int? gsmSignal;
  final double? voltage;
  final bool? ignitionOn; // true = ACC high (engine on), null = unknown

  /// When the device last reported ACC (V61). Null means never reported —
  /// the freshness check in machineOnOffStatus treats it as unknown.
  final DateTime? ignitionUpdatedAt;
  final DateTime? lastTelemetryAt;

  /// Device-confirmed fence relay state: ON, OFF, or UNKNOWN.
  final String? fencingState;

  const Machine({
    required this.id,
    required this.machineId,
    this.organizationId,
    this.customerId,
    required this.name,
    this.model,
    this.serialNumber,
    required this.status,
    required this.isOnline,
    this.imei,
    this.simNumber,
    this.simExpiryDate,
    this.protocolType,
    this.firmwareVersion,
    this.customerName,
    this.lastSeenAt,
    required this.createdAt,
    this.updatedAt,
    this.batteryPct,
    this.charging,
    this.gsmSignal,
    this.voltage,
    this.ignitionOn,
    this.ignitionUpdatedAt,
    this.lastTelemetryAt,
    this.fencingState,
  });

  factory Machine.fromJson(Map<String, dynamic> json) {
    return Machine(
      id: json['id'] as String,
      machineId: json['machineId'] as String? ?? '',
      organizationId: json['organizationId'] as String?,
      customerId: json['customerId'] as String?,
      name: json['name'] as String? ?? '',
      model: json['model'] as String?,
      serialNumber: json['serialNumber'] as String?,
      status: json['status'] as String? ?? 'OFFLINE',
      isOnline: json['isOnline'] as bool? ?? false,
      imei: json['imei'] as String?,
      simNumber: json['simNumber'] as String?,
      simExpiryDate: json['simExpiryDate'] == null
          ? null
          : DateTime.tryParse(json['simExpiryDate'] as String),
      protocolType: json['protocolType'] as String?,
      firmwareVersion: json['firmwareVersion'] as String?,
      customerName: json['customerName'] as String?,
      lastSeenAt: AppDateUtils.parse(json['lastSeenAt'] as String?),
      createdAt: json['createdAt'] != null
          ? AppDateUtils.parseStrict(json['createdAt'] as String)
          : DateTime.now(),
      updatedAt: AppDateUtils.parse(json['updatedAt'] as String?),
      // Latest telemetry from devices table (V33/V35 columns)
      batteryPct: (json['batteryPct'] as num?)?.toInt(),
      charging: json['charging'] as bool?,
      gsmSignal: (json['gsmSignal'] as num?)?.toInt(),
      voltage: (json['voltage'] as num?)?.toDouble(),
      ignitionOn: json['ignitionOn'] as bool?,
      ignitionUpdatedAt: AppDateUtils.parse(
        json['ignitionUpdatedAt'] as String?,
      ),
      lastTelemetryAt: AppDateUtils.parse(json['lastTelemetryAt'] as String?),
      fencingState: json['fencingState'] as String?,
    );
  }

  bool get isOnlineStatus => isOnline;
  bool get isFault => status == 'FAULT';
  bool get isInStock => status == 'IN_STOCK';
}

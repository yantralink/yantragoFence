import 'package:yantrago/models/telemetry.dart';

MachineStatusSnapshot decision(
  bool? fault,
  bool? charging, {
  int revision = 1,
  DateTime? boundAt,
  DateTime? validUntil,
}) => MachineStatusSnapshot(
  fenceFault: fault,
  charging: charging,
  revision: revision,
  rulesVersion: 1,
  boundAt: boundAt,
  validUntil: validUntil ?? DateTime.now().add(const Duration(minutes: 15)),
);

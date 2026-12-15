import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

/// Device-reported ON/OFF state shown on the Machine Listing screen.
enum MachineOnOffStatus { on, off, unknown }

/// Maps a machine to its listing status.
///
/// Only the device-reported ACC/ignition state (`ignitionOn`) decides
/// ON/OFF. The relay/fencing state and connectivity do not establish
/// whether the machine is running, so anything other than a reported
/// ACC high or low is [MachineOnOffStatus.unknown]. A live override
/// from the telemetry socket takes precedence over the REST snapshot
/// and is inherently fresh (the socket merge drops frames older than
/// 5 minutes). The REST snapshot is trusted only while fresh: a value
/// older than [kAccFreshnessWindow], or one never timestamped, is
/// unknown — a dead device must not keep showing its last state.
MachineOnOffStatus machineOnOffStatus(Machine machine, {bool? liveIgnitionOn}) {
  if (liveIgnitionOn != null) {
    return liveIgnitionOn ? MachineOnOffStatus.on : MachineOnOffStatus.off;
  }
  final ignitionOn = machine.ignitionOn;
  if (ignitionOn == null || !isAccFresh(machine.ignitionUpdatedAt)) {
    return MachineOnOffStatus.unknown;
  }
  return ignitionOn ? MachineOnOffStatus.on : MachineOnOffStatus.off;
}

/// Single status-to-appearance mapping, so the status pill, fence
/// strip, dot, label and shield icon always agree.
@immutable
class MachineStatusStyle {
  /// Pill background, status text, dot and shield color.
  final Color strong;

  /// Fence status strip background.
  final Color soft;

  /// Text color on a [strong]-filled pill.
  final Color onStrong;

  /// Shield icon for the fence status strip.
  final String shieldAsset;

  /// State label color on the [soft] strip surface. For OFF this is
  /// darker than [strong] so small text meets WCAG AA contrast.
  final Color softSurfaceText;

  const MachineStatusStyle({
    required this.strong,
    required this.soft,
    required this.onStrong,
    required this.shieldAsset,
    required this.softSurfaceText,
  });

  factory MachineStatusStyle.resolve(
    MachineListTheme colors,
    MachineOnOffStatus status,
  ) {
    switch (status) {
      case MachineOnOffStatus.on:
        return MachineStatusStyle(
          strong: colors.statusOn,
          soft: colors.statusOnSoft,
          onStrong: colors.onStatus,
          shieldAsset: MachineListAssets.fenceOn,
          softSurfaceText: colors.statusOn,
        );
      case MachineOnOffStatus.off:
        return MachineStatusStyle(
          strong: colors.statusOff,
          soft: colors.statusOffSoft,
          onStrong: colors.onStatus,
          shieldAsset: MachineListAssets.fenceOff,
          softSurfaceText: colors.statusOffText,
        );
      case MachineOnOffStatus.unknown:
        return MachineStatusStyle(
          strong: colors.statusUnknown,
          soft: colors.statusUnknownSoft,
          onStrong: colors.onStatus,
          shieldAsset: MachineListAssets.fenceOff,
          softSurfaceText: colors.statusUnknown,
        );
    }
  }

  static MachineStatusStyle of(
    BuildContext context,
    MachineOnOffStatus status,
  ) => MachineStatusStyle.resolve(MachineListTheme.of(context), status);
}

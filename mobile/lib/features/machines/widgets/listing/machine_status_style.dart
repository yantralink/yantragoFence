import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/models/machine.dart';

/// Device-confirmed ON/OFF state shown on the Machine Listing screen.
enum MachineOnOffStatus { on, off, unknown }

/// Maps a machine to its listing status.
///
/// Only the device-confirmed relay state (`fencingState`) decides ON/OFF.
/// ACC and connectivity do not establish relay state, so anything other
/// than a confirmed ON or OFF is [MachineOnOffStatus.unknown].
MachineOnOffStatus machineOnOffStatus(Machine machine) {
  if (machine.isFencingOn) return MachineOnOffStatus.on;
  if (machine.isFencingOff) return MachineOnOffStatus.off;
  return MachineOnOffStatus.unknown;
}

/// Single status-to-appearance mapping, so the summary counts, status
/// pill, fence strip, dot, label and shield icon always agree.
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

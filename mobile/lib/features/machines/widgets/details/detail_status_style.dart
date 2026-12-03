import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

/// Single status-to-appearance mapping for the Machine Details screen,
/// so the hero card, header chip, machine-state info card and control
/// buttons always agree. Reuses the confirmed-state derivation of the
/// Machine Listing screen.
@immutable
class DetailStatusStyle {
  /// Status text, icon tint and indicator color.
  final Color strong;

  /// Hero card background.
  final Color soft;

  /// Hero headline color. For OFF this is the deeper danger red so the
  /// 30sp headline keeps strong contrast on the soft red surface.
  final Color headline;

  /// Power icon for the hero and machine-state card.
  final String powerAsset;

  const DetailStatusStyle({
    required this.strong,
    required this.soft,
    required this.headline,
    required this.powerAsset,
  });

  factory DetailStatusStyle.resolve(
    MachineDetailTheme colors,
    MachineOnOffStatus status,
  ) {
    switch (status) {
      case MachineOnOffStatus.on:
        return DetailStatusStyle(
          strong: colors.statusOn,
          soft: colors.statusOnSoft,
          headline: colors.statusOn,
          powerAsset: MachineDetailAssets.power,
        );
      case MachineOnOffStatus.off:
        return DetailStatusStyle(
          strong: colors.statusOff,
          soft: colors.statusOffSoft,
          headline: colors.dangerDeep,
          powerAsset: MachineDetailAssets.powerOff,
        );
      case MachineOnOffStatus.unknown:
        return DetailStatusStyle(
          strong: colors.statusNeutral,
          soft: colors.statusNeutralSoft,
          headline: colors.statusNeutral,
          powerAsset: MachineDetailAssets.power,
        );
    }
  }

  static DetailStatusStyle of(
    BuildContext context,
    MachineOnOffStatus status,
  ) => DetailStatusStyle.resolve(MachineDetailTheme.of(context), status);
}

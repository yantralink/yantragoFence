import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';

/// Large ON/OFF control button for the Machine Details screen: bold
/// label with a BOLD power icon, tinted per action. Shows a pending
/// indicator and blocks further taps while a command is in flight —
/// the actual command wiring arrives in Phase 5.
class DetailControlButton extends StatelessWidget {
  final String label;
  final String iconAsset;
  final Color color;
  final bool pending;
  final VoidCallback? onPressed;

  const DetailControlButton({
    super.key,
    required this.label,
    required this.iconAsset,
    required this.color,
    required this.pending,
    required this.onPressed,
  });

  /// Green "turn on" action.
  factory DetailControlButton.turnOn(
    BuildContext context, {
    required String label,
    required bool pending,
    VoidCallback? onPressed,
  }) => DetailControlButton(
    label: label,
    iconAsset: MachineDetailAssets.power,
    color: MachineDetailTheme.of(context).statusOn,
    pending: pending,
    onPressed: onPressed,
  );

  /// Red "turn off" action.
  factory DetailControlButton.turnOff(
    BuildContext context, {
    required String label,
    required bool pending,
    VoidCallback? onPressed,
  }) => DetailControlButton(
    label: label,
    iconAsset: MachineDetailAssets.powerOff,
    color: MachineDetailTheme.of(context).statusOff,
    pending: pending,
    onPressed: onPressed,
  );

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyLarge;
    return SizedBox(
      height: MachineDetailDims.controlButtonHeight,
      child: FilledButton(
        onPressed: pending ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          disabledBackgroundColor: color.withValues(alpha: 0.6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MachineDetailDims.cardRadius),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (pending)
              const SizedBox(
                width: MachineDetailDims.controlIcon,
                height: MachineDetailDims.controlIcon,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white,
                ),
              )
            else
              MachineDetailIcon(
                iconAsset,
                size: MachineDetailDims.controlIcon,
                color: Colors.white,
              ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                style: MachineDetailText.controlButton(
                  base,
                ).copyWith(color: Colors.white),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

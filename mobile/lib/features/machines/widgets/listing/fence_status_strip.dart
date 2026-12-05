import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

/// Filled status pill, e.g. "MACHINE ON" / "MACHINE OFF".
class MachineStatusPill extends StatelessWidget {
  final String label;
  final MachineOnOffStatus status;

  const MachineStatusPill({
    super.key,
    required this.label,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    final style = MachineStatusStyle.of(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: style.strong,
        borderRadius: MachineListDims.pillBorderRadius,
      ),
      child: Text(
        label,
        style: MachineListText.status(style.onStrong, fontSize: 13),
      ),
    );
  }
}

/// Fence status strip — the only place the shield/fence symbol appears.
/// Surface, shield, dot and state label all follow the same [status].
class FenceStatusStrip extends StatelessWidget {
  final MachineOnOffStatus status;
  final String title;

  /// Supporting line, e.g. "Fence OFF · confirmed".
  final String detail;

  /// Short state label, e.g. "ON" / "OFF".
  final String stateLabel;

  const FenceStatusStrip({
    super.key,
    required this.status,
    required this.title,
    required this.detail,
    required this.stateLabel,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    final style = MachineStatusStyle.of(context, status);
    return Container(
      constraints: const BoxConstraints(
        minHeight: MachineListDims.minTouchTarget,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: style.soft,
        borderRadius: MachineListDims.stripBorderRadius,
      ),
      child: Row(
        children: [
          MachineListIcon(
            style.shieldAsset,
            size: MachineListDims.iconLarge,
            color: style.strong,
          ),
          const SizedBox(width: MachineListDims.iconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: MachineListText.sectionLabel(colors)),
                const SizedBox(height: 2),
                Text(detail, style: MachineListText.supporting(colors)),
              ],
            ),
          ),
          const SizedBox(width: MachineListDims.iconGap),
          MachineStatusDot(color: style.strong),
          const SizedBox(width: MachineListDims.iconGap / 2),
          Text(
            stateLabel,
            style: MachineListText.status(style.softSurfaceText),
          ),
        ],
      ),
    );
  }
}

/// Small solid status dot. Static by design — no pulsing or flashing.
class MachineStatusDot extends StatelessWidget {
  final Color color;

  const MachineStatusDot({super.key, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: MachineListDims.statusDot,
    height: MachineListDims.statusDot,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

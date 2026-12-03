import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

/// Machine summary strip — controller symbol, total machine count, and
/// the confirmed ON / OFF counts. Labels arrive already localized and
/// computed from the real machine list.
class MachineSummaryStrip extends StatelessWidget {
  final String totalLabel;
  final String onLabel;
  final String offLabel;

  const MachineSummaryStrip({
    super.key,
    required this.totalLabel,
    required this.onLabel,
    required this.offLabel,
  });

  static const double _iconBox = 48;

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(MachineListDims.sectionGap),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: MachineListDims.stripBorderRadius,
        border: Border.all(color: colors.cardBorder),
        boxShadow: MachineListDims.cardShadow(colors),
      ),
      child: Row(
        children: [
          Container(
            width: _iconBox,
            height: _iconBox,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.softGreen,
              borderRadius: MachineListDims.pillBorderRadius,
            ),
            child: const MachineListIcon(
              MachineListAssets.machineRouter,
              size: MachineListDims.iconLarge,
            ),
          ),
          const SizedBox(width: MachineListDims.sectionGap),
          Expanded(
            // Wraps onto further lines on narrow screens / large text.
            child: Wrap(
              spacing: MachineListDims.sectionGap,
              runSpacing: MachineListDims.iconGap / 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(totalLabel, style: MachineListText.summaryTotal(colors)),
                _StatusCount(label: onLabel, status: MachineOnOffStatus.on),
                _StatusCount(label: offLabel, status: MachineOnOffStatus.off),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCount extends StatelessWidget {
  final String label;
  final MachineOnOffStatus status;

  const _StatusCount({required this.label, required this.status});

  @override
  Widget build(BuildContext context) {
    final style = MachineStatusStyle.of(context, status);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MachineStatusDot(color: style.strong),
        const SizedBox(width: MachineListDims.iconGap / 2),
        Flexible(
          child: Text(label, style: MachineListText.status(style.strong)),
        ),
      ],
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

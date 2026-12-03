import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';

/// One metadata entry: outline icon, small label, and its value.
class MachineMetadataItem extends StatelessWidget {
  final String iconAsset;
  final String label;
  final String value;

  const MachineMetadataItem({
    super.key,
    required this.iconAsset,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MachineListIcon(iconAsset, color: colors.deepGreen),
        const SizedBox(width: MachineListDims.iconGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: MachineListText.metaLabel(colors)),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: MachineListText.metaValue(colors),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Two balanced metadata columns separated by a thin divider. Stacks
/// vertically when the row is too narrow or system text is enlarged.
class MachineMetadataRow extends StatelessWidget {
  final Widget left;
  final Widget right;

  const MachineMetadataRow({
    super.key,
    required this.left,
    required this.right,
  });

  static const double _minSideBySideWidth = 280;
  static const double _maxSideBySideTextScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final sideBySide =
            constraints.maxWidth >= _minSideBySideWidth &&
            textScale <= _maxSideBySideTextScale;
        if (!sideBySide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              left,
              Divider(
                height: MachineListDims.sectionGap * 1.5,
                color: colors.divider,
              ),
              right,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: left),
              VerticalDivider(
                width: MachineListDims.sectionGap * 1.5,
                thickness: 1,
                color: colors.divider,
              ),
              Expanded(child: right),
            ],
          ),
        );
      },
    );
  }
}

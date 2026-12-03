import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';

/// One tile of the six-card information grid: small BOLD icon, short
/// label, large value and optional supporting detail. Value color is
/// passed per state so machine state, fence fault and neutral readings
/// never borrow each other's colors.
class DetailInfoCard extends StatelessWidget {
  final String iconAsset;
  final Color iconColor;
  final String label;
  final String value;
  final Color valueColor;
  final String? detail;

  /// Optional trailing indicator at the end of the label row — used for
  /// the glowing bulb on the charging and fence-fault cards.
  final Widget? trailing;

  const DetailInfoCard({
    super.key,
    required this.iconAsset,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.valueColor,
    this.detail,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;

    return Container(
      padding: const EdgeInsets.all(MachineDetailDims.cardPadding),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(MachineDetailDims.cardRadius),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              MachineDetailIcon(
                iconAsset,
                size: MachineDetailDims.infoIcon,
                color: iconColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: MachineDetailText.cardTitle(
                    base,
                  ).copyWith(color: colors.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  value,
                  style: MachineDetailText.cardValue(
                    base,
                  ).copyWith(color: valueColor),
                  // Two lines at most: rows stay height-consistent through
                  // IntrinsicHeight, and a long honest value (e.g. English
                  // "Not available" at narrow widths) wraps instead of
                  // clipping information behind an ellipsis.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // The glow bulb lives in the value row, not the label row —
              // labels are long in all three languages and must never
              // lose width to the indicator.
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail!,
              style: MachineDetailText.supporting(
                base,
              ).copyWith(color: colors.textSecondary),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_style.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

/// Machine status hero — full-width rounded card carrying the largest
/// status statement on the screen. ON is green, OFF is red with the
/// deeper headline color, unknown/stale is neutral grey; the mapping
/// comes from [DetailStatusStyle] so it can never diverge from the
/// header chip or the machine-state information card.
class MachineStatusHero extends StatelessWidget {
  final MachineOnOffStatus status;

  /// Hero status statement, e.g. the localized "Machine is ON".
  final String statusText;

  /// Supporting line with the actual last device update time, already
  /// localized and formatted by the caller.
  final String? lastUpdateText;

  const MachineStatusHero({
    super.key,
    required this.status,
    required this.statusText,
    this.lastUpdateText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final style = DetailStatusStyle.of(context, status);
    final base = Theme.of(context).textTheme.bodyLarge;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: MachineDetailDims.cardPadding + 2,
        vertical: MachineDetailDims.cardPadding,
      ),
      decoration: BoxDecoration(
        color: style.soft,
        borderRadius: BorderRadius.circular(MachineDetailDims.cardRadius),
      ),
      child: Row(
        children: [
          MachineDetailIcon(
            style.powerAsset,
            size: MachineDetailDims.heroIcon,
            color: style.strong,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  statusText,
                  style: MachineDetailText.heroStatus(
                    base,
                  ).copyWith(color: style.headline),
                ),
                if (lastUpdateText != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    lastUpdateText!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MachineDetailText.supporting(
                      base,
                    ).copyWith(color: colors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

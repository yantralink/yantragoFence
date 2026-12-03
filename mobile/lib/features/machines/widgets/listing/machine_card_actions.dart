import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';

/// Full-width primary CTA — "View Machine Details" with a right chevron.
class MachineDetailsButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const MachineDetailsButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: colors.primaryGreen,
        foregroundColor: colors.onPrimaryGreen,
        minimumSize: const Size.fromHeight(MachineListDims.buttonMinHeight),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: const RoundedRectangleBorder(
          borderRadius: MachineListDims.controlBorderRadius,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: MachineListText.buttonLabel(colors),
            ),
          ),
          const SizedBox(width: MachineListDims.iconGap),
          MachineListIcon(
            MachineListAssets.chevronRight,
            size: MachineListDims.iconSmall,
            color: colors.onPrimaryGreen,
          ),
        ],
      ),
    );
  }
}

/// One segment of the quick-action strip.
@immutable
class MachineQuickAction {
  final String iconAsset;
  final String label;
  final VoidCallback? onTap;

  const MachineQuickAction({
    required this.iconAsset,
    required this.label,
    required this.onTap,
  });
}

/// Pale-green segmented row of equal quick actions (Location, History,
/// Control) with subtle separators.
class MachineQuickActions extends StatelessWidget {
  final List<MachineQuickAction> actions;

  const MachineQuickActions({super.key, required this.actions});

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Material(
      color: colors.softGreen,
      borderRadius: MachineListDims.controlBorderRadius,
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0)
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  indent: MachineListDims.iconGap,
                  endIndent: MachineListDims.iconGap,
                  color: colors.softGreenBorder,
                ),
              Expanded(child: _QuickActionSegment(action: actions[i])),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickActionSegment extends StatelessWidget {
  final MachineQuickAction action;

  const _QuickActionSegment({required this.action});

  static const double _minHeight = 64;

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: action.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                MachineListIcon(action.iconAsset, color: colors.deepGreen),
                const SizedBox(height: 4),
                Text(
                  action.label,
                  textAlign: TextAlign.center,
                  style: MachineListText.actionLabel(colors),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

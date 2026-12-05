import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';

/// Machine Details header — BOLD back arrow, machine name in bold deep
/// green, and the agricultural illustration faded into the page
/// background on the right. The ON/OFF state lives in the hero and the
/// machine-status card, not here. No notification or other actions, per
/// the specification.
class MachineDetailHeader extends StatelessWidget {
  /// Machine name; falls back to the generic screen title while loading.
  final String name;

  const MachineDetailHeader({super.key, required this.name});

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final base = Theme.of(context).textTheme.titleLarge;

    return Semantics(
      header: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: MachineDetailDims.headerArtworkHeight,
        ),
        child: Stack(
          children: [
            const Positioned.fill(child: _DetailHeaderArtwork()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/app/machines');
                      }
                    },
                    icon: MachineDetailIcon(
                      MachineDetailAssets.arrowLeft,
                      size: MachineDetailDims.infoIcon,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MachineDetailText.name(
                        base,
                      ).copyWith(color: colors.deepGreen),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Right-aligned farm-field illustration blended into the detail page
/// background, same treatment as the Machine Listing greeting.
class _DetailHeaderArtwork extends StatelessWidget {
  const _DetailHeaderArtwork();

  static const double _widthFactor = 0.62;

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final background = colors.pageBackground;
    final clear = background.withValues(alpha: 0);
    return ExcludeSemantics(
      child: Align(
        alignment: Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: _widthFactor,
          heightFactor: 1,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                MachineDetailAssets.farmFieldHeader,
                fit: BoxFit.cover,
                alignment: Alignment.centerRight,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [background, clear],
                    stops: const [0, 0.55],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [background, clear, clear, background, background],
                    stops: const [0, 0.22, 0.55, 0.86, 1],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';

/// Brand header — brand/organization title only. By design there is no
/// notification or other action on the right.
class MachineListBrandHeader extends StatelessWidget {
  final String title;

  const MachineListBrandHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Semantics(
      header: true,
      child: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: MachineListText.brandTitle(colors),
      ),
    );
  }
}

/// Greeting block — farmer avatar on the left, greeting and first name
/// beside it, and the farm-field artwork fading in from the right.
class FarmerGreeting extends StatelessWidget {
  final String greeting;

  /// Farmer's first name; omitted when the account has no name.
  final String? name;

  const FarmerGreeting({super.key, required this.greeting, this.name});

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    final farmerName = name?.trim() ?? '';
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: MachineListDims.greetingMinHeight,
      ),
      child: Stack(
        children: [
          const Positioned.fill(child: _FarmFieldArtwork()),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MachineListDims.pagePadding,
              vertical: MachineListDims.sectionGap,
            ),
            child: Row(
              children: [
                const _FarmerAvatar(),
                const SizedBox(width: MachineListDims.sectionGap),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        greeting,
                        style: MachineListText.greetingLabel(colors),
                      ),
                      if (farmerName.isNotEmpty)
                        Text(
                          farmerName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MachineListText.farmerName(colors),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FarmerAvatar extends StatelessWidget {
  const _FarmerAvatar();

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return Container(
      width: MachineListDims.avatar,
      height: MachineListDims.avatar,
      decoration: BoxDecoration(
        color: colors.softGreen,
        shape: BoxShape.circle,
        border: Border.all(color: colors.softGreenBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        MachineListAssets.farmerAvatar,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        // Decode at the downscaled source size.
        cacheWidth: 256,
      ),
    );
  }
}

/// Right-aligned farm-field illustration, blended into the page
/// background on its left and lower edges so text stays readable and no
/// rectangular image boundary is visible.
class _FarmFieldArtwork extends StatelessWidget {
  const _FarmFieldArtwork();

  /// Share of the greeting width the artwork may occupy.
  static const double _widthFactor = 0.68;

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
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
              Opacity(
                opacity: colors.artworkOpacity,
                child: Image.asset(
                  MachineListAssets.farmFieldHeader,
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                ),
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
                    // Fully opaque over the lowest band, which also keeps
                    // the generator mark in the source image out of view.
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

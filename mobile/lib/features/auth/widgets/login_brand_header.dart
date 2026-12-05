import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Login screen top section — farm illustration, YantraGo brand title
/// with leaf accents, Smart Fence pill and powered-by attribution.
///
/// Purely presentational: no state, no callbacks. Brand names stay
/// English (always-en, matching the prior screen).
class LoginBrandHeader extends StatelessWidget {
  const LoginBrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Farm artwork — wide 2.4:1 crop; BoxFit.cover keeps the fence
        // and solar machine in frame on narrow screens.
        AspectRatio(
          aspectRatio: LoginDims.artworkAspect,
          child: Image.asset(
            'assets/images/login_header_farm.png',
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(height: 12),

        // Brand lockup: leaf — YantraGo — leaf.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Transform.flip(
              flipX: true,
              child: TintedSvgIcon(
                'assets/icons/login/leaf.svg',
                size: LoginDims.brandIcon,
                color: colors.successGreen,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'YantraGo', // always-en: brand name
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LoginText.brandTitle(
                  base,
                ).copyWith(color: colors.deepGreen),
              ),
            ),
            const SizedBox(width: 8),
            TintedSvgIcon(
              'assets/icons/login/leaf.svg',
              size: LoginDims.brandIcon,
              color: colors.successGreen,
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Smart Fence category pill — white on deep green.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
          decoration: BoxDecoration(
            color: colors.deepGreen,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Text(
            'Smart Fence', // always-en: product category brand label
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LoginText.brandPill(base).copyWith(color: Colors.white),
          ),
        ),
        const SizedBox(height: 10),

        // Powered-by line flanked by fixed-width rules — the text scales
        // down instead of wrapping, so it stays on one line everywhere.
        Row(
          children: [
            SizedBox(width: 28, child: Divider(color: colors.border)),
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Powered by Electstark Technology', // always-en: attribution
                  maxLines: 1,
                  style: LoginText.attribution(
                    base,
                  ).copyWith(color: colors.textSecondary),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(width: 28, child: Divider(color: colors.border)),
          ],
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Login screen top section — farm illustration, YantraGo brand title
/// with leaf accents, Smart Fence pill, tagline, powered-by attribution
/// and the "Your farm. Your control." trust strip (Login UI v1, Phase 3).
///
/// Purely presentational: no state, no callbacks. Brand names stay
/// English (always-en, matching the prior screen); the tagline and
/// trust strip are localized because they are sentences the farmer
/// reads.
class LoginBrandHeader extends StatelessWidget {
  const LoginBrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = LoginTheme.of(context);
    final l10n = context.l10n;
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

        Text(
          l10n.loginTagline,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LoginText.tagline(base).copyWith(color: colors.textPrimary),
        ),
        const SizedBox(height: 8),

        // Powered-by line flanked by thin rules, per the reference.
        Row(
          children: [
            Expanded(child: Divider(color: colors.border)),
            Flexible(
              flex: 14,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Powered by Electstark Technology', // always-en: attribution
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: LoginText.attribution(
                    base,
                  ).copyWith(color: colors.textSecondary),
                ),
              ),
            ),
            Expanded(child: Divider(color: colors.border)),
          ],
        ),
        const SizedBox(height: 14),

        // Trust strip — light green pill with shield-check.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.greenSurface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TintedSvgIcon(
                'assets/icons/login/shield_check.svg',
                size: LoginDims.panelIcon,
                color: colors.successGreen,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.loginTrustStrip,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: LoginText.trustStrip(
                    base,
                  ).copyWith(color: colors.deepGreen),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

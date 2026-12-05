import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/locale/locale_controller.dart';
import 'package:yantrago/core/locale/supported_locales.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Compact language picker for the login screen (pre-login language choice).
///
/// Shows native language names (English / हिन्दी / मराठी — always in their
/// own script, never translated via ARB). Tapping a choice switches the UI
/// language immediately and persists the device-level preference, so the
/// selection survives logout and account switches (Phase 3 policy).
class LanguagePickerRow extends ConsumerWidget {
  const LanguagePickerRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentCode = ref.watch(localeControllerProvider).locale.languageCode;
    final colors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyLarge;

    final chips = kLanguageChoices.entries
        .map(
          (entry) => _LanguageChip(
            // Login shows the short native name; the shared choice
            // map keeps its full labels for the settings page.
            label: entry.value.split(' (').first,
            selected: currentCode == entry.key,
            colors: colors,
            base: base,
            onTap: () {
              ref
                  .read(localeControllerProvider.notifier)
                  .setLocale(Locale(entry.key));
            },
          ),
        )
        .toList();

    // Always one line: chips keep their natural width and the whole row
    // scales down uniformly only when it would exceed the card.
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Login-design chip: green fill + check mark when selected, outlined
/// white pill otherwise. Same setLocale callback the ChoiceChip used.
class _LanguageChip extends StatelessWidget {
  final String label;
  final bool selected;
  final LoginTheme colors;
  final TextStyle? base;
  final VoidCallback onTap;

  const _LanguageChip({
    required this.label,
    required this.selected,
    required this.colors,
    required this.base,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(LoginDims.chipMinHeight / 2);
    final textStyle = LoginText.chip(
      base,
    ).copyWith(color: selected ? Colors.white : colors.textPrimary);

    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? colors.primaryGreen : colors.cardSurface,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: LoginDims.chipMinHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: selected ? Colors.transparent : colors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Container(
                    width: 20,
                    height: 20,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: TintedSvgIcon(
                        'assets/icons/login/check.svg',
                        size: 12,
                        color: colors.primaryGreen,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    style: textStyle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

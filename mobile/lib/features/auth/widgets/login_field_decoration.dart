import 'package:flutter/material.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Field decoration per the Login UI spec: white fill, 14dp radius,
/// 1dp #E2E8E5 outline, deep-green prefix icon. Visual only — the
/// surrounding TextFormField keeps its controller and validator.
InputDecoration loginFieldDecoration({
  required LoginTheme colors,
  required TextStyle? base,
  required String hint,
  String? iconAsset,
  Widget? prefix,
  Widget? suffix,
}) {
  OutlineInputBorder outline(Color color, [double width = 1]) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(LoginDims.inputRadius),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  return InputDecoration(
    hintText: hint,
    hintStyle: LoginText.inputValue(base).copyWith(color: colors.textSecondary),
    prefixIcon: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 14),
        prefix ??
            TintedSvgIcon(
              iconAsset!,
              size: LoginDims.inputIcon,
              color: colors.deepGreen,
            ),
        const SizedBox(width: 12),
        // Thin separator between icon and text, per the reference.
        Container(width: 1, height: 24, color: colors.border),
        const SizedBox(width: 4),
      ],
    ),
    prefixIconConstraints: const BoxConstraints(minWidth: 56, minHeight: 24),
    suffixIcon: suffix,
    filled: true,
    fillColor: colors.cardSurface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
    border: outline(colors.border),
    enabledBorder: outline(colors.border),
    focusedBorder: outline(colors.primaryGreen, 1.5),
    errorBorder: outline(colors.dangerRed),
    focusedErrorBorder: outline(colors.dangerRed, 1.5),
  );
}

import 'package:flutter/material.dart';

/// Login screen colors (YantraGo Login UI v1 design tokens, Section 2 of
/// the implementation guide — exact HEX values).
///
/// Scoped to the Login screen so the rest of the app keeps the global
/// theme. The dark variant is a derived counterpart — the specification
/// only defines the light palette.
@immutable
class LoginTheme extends ThemeExtension<LoginTheme> {
  /// Primary Green #087A35 — Login button, selected language, actions.
  final Color primaryGreen;

  /// Deep Green #075C2B — brand title and bold icon strokes.
  final Color deepGreen;

  /// Success Green #16A34A — positive accents.
  final Color successGreen;

  /// Light Green Surface #E8F6EC — trust strip and helper panel.
  final Color greenSurface;

  /// Page Background #F6FBF4 — overall screen background.
  final Color pageBackground;

  /// Card / Input Background #FFFFFF.
  final Color cardSurface;

  /// Border / Divider #E2E8E5 — input outlines and separators.
  final Color border;

  /// Primary Text #17212F — headings and main labels.
  final Color textPrimary;

  /// Secondary Text / Placeholder #667085.
  final Color textSecondary;

  /// Link Blue #0D6EFD — Privacy Policy link.
  final Color linkBlue;

  /// Warning Amber #F59E0B — existing warning state only.
  final Color warningAmber;

  /// Danger Red #E52424 — existing error state only.
  final Color dangerRed;

  const LoginTheme({
    required this.primaryGreen,
    required this.deepGreen,
    required this.successGreen,
    required this.greenSurface,
    required this.pageBackground,
    required this.cardSurface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.linkBlue,
    required this.warningAmber,
    required this.dangerRed,
  });

  static LoginTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<LoginTheme>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  /// Exact light tokens from the approved specification.
  static const LoginTheme light = LoginTheme(
    primaryGreen: Color(0xFF087A35),
    deepGreen: Color(0xFF075C2B),
    successGreen: Color(0xFF16A34A),
    greenSurface: Color(0xFFE8F6EC),
    pageBackground: Color(0xFFF6FBF4),
    cardSurface: Color(0xFFFFFFFF),
    border: Color(0xFFE2E8E5),
    textPrimary: Color(0xFF17212F),
    textSecondary: Color(0xFF667085),
    linkBlue: Color(0xFF0D6EFD),
    warningAmber: Color(0xFFF59E0B),
    dangerRed: Color(0xFFE52424),
  );

  /// Derived dark counterpart; brightened accents keep their identity
  /// on dark surfaces.
  static const LoginTheme dark = LoginTheme(
    primaryGreen: Color(0xFF3FA06F),
    deepGreen: Color(0xFF9CD4B4),
    successGreen: Color(0xFF4ADE80),
    greenSurface: Color(0xFF14301F),
    pageBackground: Color(0xFF12181B),
    cardSurface: Color(0xFF1B2422),
    border: Color(0xFF2C3A35),
    textPrimary: Color(0xFFE8EEF0),
    textSecondary: Color(0xFFA8B3AD),
    linkBlue: Color(0xFF60A5FA),
    warningAmber: Color(0xFFFBBF24),
    dangerRed: Color(0xFFF87171),
  );

  @override
  LoginTheme copyWith({
    Color? primaryGreen,
    Color? deepGreen,
    Color? successGreen,
    Color? greenSurface,
    Color? pageBackground,
    Color? cardSurface,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? linkBlue,
    Color? warningAmber,
    Color? dangerRed,
  }) {
    return LoginTheme(
      primaryGreen: primaryGreen ?? this.primaryGreen,
      deepGreen: deepGreen ?? this.deepGreen,
      successGreen: successGreen ?? this.successGreen,
      greenSurface: greenSurface ?? this.greenSurface,
      pageBackground: pageBackground ?? this.pageBackground,
      cardSurface: cardSurface ?? this.cardSurface,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      linkBlue: linkBlue ?? this.linkBlue,
      warningAmber: warningAmber ?? this.warningAmber,
      dangerRed: dangerRed ?? this.dangerRed,
    );
  }

  @override
  LoginTheme lerp(ThemeExtension<LoginTheme>? other, double t) {
    if (other is! LoginTheme) return this;
    return LoginTheme(
      primaryGreen: Color.lerp(primaryGreen, other.primaryGreen, t)!,
      deepGreen: Color.lerp(deepGreen, other.deepGreen, t)!,
      successGreen: Color.lerp(successGreen, other.successGreen, t)!,
      greenSurface: Color.lerp(greenSurface, other.greenSurface, t)!,
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      linkBlue: Color.lerp(linkBlue, other.linkBlue, t)!,
      warningAmber: Color.lerp(warningAmber, other.warningAmber, t)!,
      dangerRed: Color.lerp(dangerRed, other.dangerRed, t)!,
    );
  }
}

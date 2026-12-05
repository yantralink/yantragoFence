import 'package:flutter/material.dart';

/// Profile & Splash screen colors (YantraGo Profile & Splash UI redesign,
/// Section 3 of the implementation document — exact HEX values).
///
/// Scoped to these two screens so the rest of the app keeps the global
/// theme. The dark variant is a derived counterpart — the specification
/// only defines the light palette.
@immutable
class ProfileTheme extends ThemeExtension<ProfileTheme> {
  /// Primary Green #087A35 — profile title, active state, brand.
  final Color primaryGreen;

  /// Deep Green #075C2B — strong headings and brand emphasis.
  final Color deepGreen;

  /// Success Green #16A34A — positive states / subtle accents.
  final Color successGreen;

  /// Blue Accent #2563EB — settings row icons and secondary actions.
  final Color blueAccent;

  /// Page Background #F7FAF7.
  final Color pageBackground;

  /// Card Surface #FFFFFF.
  final Color cardSurface;

  /// Primary Text #17212F — names and important labels.
  final Color textPrimary;

  /// Secondary Text #667085 — phone, descriptions, helper text.
  final Color textSecondary;

  /// Muted Text #98A2B3 — metadata and disabled states.
  final Color mutedText;

  /// Border / Divider #E2E8E5.
  final Color border;

  /// Danger Red #DC2626 — logout action only.
  final Color dangerRed;

  /// Soft Green #E8F6EC — selected/active subtle surface.
  final Color softGreen;

  /// Soft Blue #EFF6FF — secondary information surface.
  final Color softBlue;

  /// Splash background top — pale mint/cream per the reference.
  final Color splashBackgroundTop;

  /// Splash background bottom — slightly deeper mint before the field.
  final Color splashBackgroundBottom;

  const ProfileTheme({
    required this.primaryGreen,
    required this.deepGreen,
    required this.successGreen,
    required this.blueAccent,
    required this.pageBackground,
    required this.cardSurface,
    required this.textPrimary,
    required this.textSecondary,
    required this.mutedText,
    required this.border,
    required this.dangerRed,
    required this.softGreen,
    required this.softBlue,
    required this.splashBackgroundTop,
    required this.splashBackgroundBottom,
  });

  static ProfileTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<ProfileTheme>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  /// Exact light tokens from the approved specification.
  static const ProfileTheme light = ProfileTheme(
    primaryGreen: Color(0xFF087A35),
    deepGreen: Color(0xFF075C2B),
    successGreen: Color(0xFF16A34A),
    blueAccent: Color(0xFF2563EB),
    pageBackground: Color(0xFFF7FAF7),
    cardSurface: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF17212F),
    textSecondary: Color(0xFF667085),
    mutedText: Color(0xFF98A2B3),
    border: Color(0xFFE2E8E5),
    dangerRed: Color(0xFFDC2626),
    softGreen: Color(0xFFE8F6EC),
    softBlue: Color(0xFFEFF6FF),
    splashBackgroundTop: Color(0xFFF1FAEB),
    splashBackgroundBottom: Color(0xFFE5F3DC),
  );

  /// Derived dark counterpart; brightened accents keep their identity
  /// on dark surfaces.
  static const ProfileTheme dark = ProfileTheme(
    primaryGreen: Color(0xFF3FA06F),
    deepGreen: Color(0xFF9CD4B4),
    successGreen: Color(0xFF4ADE80),
    blueAccent: Color(0xFF7FA9F5),
    pageBackground: Color(0xFF12181B),
    cardSurface: Color(0xFF1B2422),
    textPrimary: Color(0xFFE8EEF0),
    textSecondary: Color(0xFFA8B3AD),
    mutedText: Color(0xFF6E7B76),
    border: Color(0xFF2C3A35),
    dangerRed: Color(0xFFF87171),
    softGreen: Color(0xFF14301F),
    softBlue: Color(0xFF16283E),
    splashBackgroundTop: Color(0xFF15211A),
    splashBackgroundBottom: Color(0xFF0F1A13),
  );

  @override
  ProfileTheme copyWith({
    Color? primaryGreen,
    Color? deepGreen,
    Color? successGreen,
    Color? blueAccent,
    Color? pageBackground,
    Color? cardSurface,
    Color? textPrimary,
    Color? textSecondary,
    Color? mutedText,
    Color? border,
    Color? dangerRed,
    Color? softGreen,
    Color? softBlue,
    Color? splashBackgroundTop,
    Color? splashBackgroundBottom,
  }) {
    return ProfileTheme(
      primaryGreen: primaryGreen ?? this.primaryGreen,
      deepGreen: deepGreen ?? this.deepGreen,
      successGreen: successGreen ?? this.successGreen,
      blueAccent: blueAccent ?? this.blueAccent,
      pageBackground: pageBackground ?? this.pageBackground,
      cardSurface: cardSurface ?? this.cardSurface,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      mutedText: mutedText ?? this.mutedText,
      border: border ?? this.border,
      dangerRed: dangerRed ?? this.dangerRed,
      softGreen: softGreen ?? this.softGreen,
      softBlue: softBlue ?? this.softBlue,
      splashBackgroundTop: splashBackgroundTop ?? this.splashBackgroundTop,
      splashBackgroundBottom:
          splashBackgroundBottom ?? this.splashBackgroundBottom,
    );
  }

  @override
  ProfileTheme lerp(ThemeExtension<ProfileTheme>? other, double t) {
    if (other is! ProfileTheme) return this;
    return ProfileTheme(
      primaryGreen: Color.lerp(primaryGreen, other.primaryGreen, t)!,
      deepGreen: Color.lerp(deepGreen, other.deepGreen, t)!,
      successGreen: Color.lerp(successGreen, other.successGreen, t)!,
      blueAccent: Color.lerp(blueAccent, other.blueAccent, t)!,
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      border: Color.lerp(border, other.border, t)!,
      dangerRed: Color.lerp(dangerRed, other.dangerRed, t)!,
      softGreen: Color.lerp(softGreen, other.softGreen, t)!,
      softBlue: Color.lerp(softBlue, other.softBlue, t)!,
      splashBackgroundTop: Color.lerp(
        splashBackgroundTop,
        other.splashBackgroundTop,
        t,
      )!,
      splashBackgroundBottom: Color.lerp(
        splashBackgroundBottom,
        other.splashBackgroundBottom,
        t,
      )!,
    );
  }
}

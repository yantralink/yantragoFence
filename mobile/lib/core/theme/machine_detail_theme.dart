import 'package:flutter/material.dart';

/// Machine Details screen colors (Moraya Agrotech Machine Details v1
/// design tokens, Section 4 of the implementation guide).
///
/// Scoped to the Machine Details screen so the rest of the app keeps the
/// global theme. The dark variant is a derived counterpart — the
/// specification only defines the light palette.
@immutable
class MachineDetailTheme extends ThemeExtension<MachineDetailTheme> {
  final Color pageBackground;
  final Color cardSurface;
  final Color primaryGreen;
  final Color deepGreen;
  final Color border;
  final Color divider;

  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  /// Machine ON: strong accent and its soft hero surface.
  final Color statusOn;
  final Color statusOnSoft;

  /// Machine OFF: strong accent, deep headline color and soft surface.
  final Color statusOff;
  final Color dangerDeep;
  final Color statusOffSoft;

  /// Unknown / stale: neutral grey, never rendered as ON or OFF.
  final Color statusNeutral;
  final Color statusNeutralSoft;

  /// Schedule and location blue, plus its soft sub-panel surface.
  final Color blueAction;
  final Color blueSoft;

  final Color tealAccent;
  final Color amberAccent;

  const MachineDetailTheme({
    required this.pageBackground,
    required this.cardSurface,
    required this.primaryGreen,
    required this.deepGreen,
    required this.border,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.statusOn,
    required this.statusOnSoft,
    required this.statusOff,
    required this.dangerDeep,
    required this.statusOffSoft,
    required this.statusNeutral,
    required this.statusNeutralSoft,
    required this.blueAction,
    required this.blueSoft,
    required this.tealAccent,
    required this.amberAccent,
  });

  /// Exact light tokens from the approved specification.
  static MachineDetailTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MachineDetailTheme>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  static const MachineDetailTheme light = MachineDetailTheme(
    pageBackground: Color(0xFFF7FAF7),
    cardSurface: Color(0xFFFFFFFF),
    primaryGreen: Color(0xFF087A35),
    deepGreen: Color(0xFF075C2B),
    border: Color(0xFFE2E8E5),
    divider: Color(0xFFE2E8E5),
    textPrimary: Color(0xFF17212F),
    textSecondary: Color(0xFF667085),
    textMuted: Color(0xFF98A2B3),
    statusOn: Color(0xFF16A34A),
    statusOnSoft: Color(0xFFE8F6EC),
    statusOff: Color(0xFFE52424),
    dangerDeep: Color(0xFFB91C1C),
    statusOffSoft: Color(0xFFFDE9E8),
    statusNeutral: Color(0xFF64748B),
    statusNeutralSoft: Color(0xFFF1F5F9),
    blueAction: Color(0xFF2563EB),
    blueSoft: Color(0xFFEFF6FF),
    tealAccent: Color(0xFF0F9D91),
    amberAccent: Color(0xFFF59E0B),
  );

  /// Derived dark counterpart; brightened accents keep their identity
  /// on dark surfaces.
  static const MachineDetailTheme dark = MachineDetailTheme(
    pageBackground: Color(0xFF12181B),
    cardSurface: Color(0xFF1B2422),
    primaryGreen: Color(0xFF3FA06F),
    deepGreen: Color(0xFF9CD4B4),
    border: Color(0xFF2C3A35),
    divider: Color(0xFF2C3A35),
    textPrimary: Color(0xFFE8EEF0),
    textSecondary: Color(0xFFA8B3AD),
    textMuted: Color(0xFF7D8A84),
    statusOn: Color(0xFF4ADE80),
    statusOnSoft: Color(0xFF14301F),
    statusOff: Color(0xFFF87171),
    dangerDeep: Color(0xFFFCA5A5),
    statusOffSoft: Color(0xFF3A1B1B),
    statusNeutral: Color(0xFF94A3B8),
    statusNeutralSoft: Color(0xFF26312D),
    blueAction: Color(0xFF60A5FA),
    blueSoft: Color(0xFF1A2A44),
    tealAccent: Color(0xFF2DD4BF),
    amberAccent: Color(0xFFFBBF24),
  );

  @override
  MachineDetailTheme copyWith({
    Color? pageBackground,
    Color? cardSurface,
    Color? primaryGreen,
    Color? deepGreen,
    Color? border,
    Color? divider,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? statusOn,
    Color? statusOnSoft,
    Color? statusOff,
    Color? dangerDeep,
    Color? statusOffSoft,
    Color? statusNeutral,
    Color? statusNeutralSoft,
    Color? blueAction,
    Color? blueSoft,
    Color? tealAccent,
    Color? amberAccent,
  }) {
    return MachineDetailTheme(
      pageBackground: pageBackground ?? this.pageBackground,
      cardSurface: cardSurface ?? this.cardSurface,
      primaryGreen: primaryGreen ?? this.primaryGreen,
      deepGreen: deepGreen ?? this.deepGreen,
      border: border ?? this.border,
      divider: divider ?? this.divider,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      statusOn: statusOn ?? this.statusOn,
      statusOnSoft: statusOnSoft ?? this.statusOnSoft,
      statusOff: statusOff ?? this.statusOff,
      dangerDeep: dangerDeep ?? this.dangerDeep,
      statusOffSoft: statusOffSoft ?? this.statusOffSoft,
      statusNeutral: statusNeutral ?? this.statusNeutral,
      statusNeutralSoft: statusNeutralSoft ?? this.statusNeutralSoft,
      blueAction: blueAction ?? this.blueAction,
      blueSoft: blueSoft ?? this.blueSoft,
      tealAccent: tealAccent ?? this.tealAccent,
      amberAccent: amberAccent ?? this.amberAccent,
    );
  }

  @override
  MachineDetailTheme lerp(ThemeExtension<MachineDetailTheme>? other, double t) {
    if (other is! MachineDetailTheme) return this;
    return MachineDetailTheme(
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      primaryGreen: Color.lerp(primaryGreen, other.primaryGreen, t)!,
      deepGreen: Color.lerp(deepGreen, other.deepGreen, t)!,
      border: Color.lerp(border, other.border, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      statusOn: Color.lerp(statusOn, other.statusOn, t)!,
      statusOnSoft: Color.lerp(statusOnSoft, other.statusOnSoft, t)!,
      statusOff: Color.lerp(statusOff, other.statusOff, t)!,
      dangerDeep: Color.lerp(dangerDeep, other.dangerDeep, t)!,
      statusOffSoft: Color.lerp(statusOffSoft, other.statusOffSoft, t)!,
      statusNeutral: Color.lerp(statusNeutral, other.statusNeutral, t)!,
      statusNeutralSoft: Color.lerp(
        statusNeutralSoft,
        other.statusNeutralSoft,
        t,
      )!,
      blueAction: Color.lerp(blueAction, other.blueAction, t)!,
      blueSoft: Color.lerp(blueSoft, other.blueSoft, t)!,
      tealAccent: Color.lerp(tealAccent, other.tealAccent, t)!,
      amberAccent: Color.lerp(amberAccent, other.amberAccent, t)!,
    );
  }
}

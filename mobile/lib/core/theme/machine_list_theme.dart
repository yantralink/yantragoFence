import 'package:flutter/material.dart';

/// Machine Listing screen colors (Moraya Agrotech v4 design tokens).
///
/// Scoped to the Machine Listing screen so the rest of the app keeps the
/// global theme. The dark variant is a derived counterpart — the v4
/// specification only defines the light palette.
@immutable
class MachineListTheme extends ThemeExtension<MachineListTheme> {
  final Color primaryGreen;
  final Color onPrimaryGreen;
  final Color deepGreen;
  final Color darkText;
  final Color bodyText;
  final Color mutedText;
  final Color pageBackground;
  final Color cardSurface;
  final Color cardBorder;
  final Color softGreen;
  final Color softGreenBorder;
  final Color divider;
  final Color shadow;

  /// Confirmed-ON status: strong color and its soft surface.
  final Color statusOn;
  final Color statusOnSoft;

  /// Confirmed-OFF status: strong color and its soft surface.
  final Color statusOff;
  final Color statusOffSoft;

  /// OFF state label on the soft surface. Darker than the pill red so
  /// small text meets WCAG AA on the light-red strip.
  final Color statusOffText;

  /// Unknown / unreported status: never rendered as ON or OFF.
  final Color statusUnknown;
  final Color statusUnknownSoft;

  /// Text color on a filled status pill.
  final Color onStatus;

  /// Opacity of the decorative farm-field artwork.
  final double artworkOpacity;

  const MachineListTheme({
    required this.primaryGreen,
    required this.onPrimaryGreen,
    required this.deepGreen,
    required this.darkText,
    required this.bodyText,
    required this.mutedText,
    required this.pageBackground,
    required this.cardSurface,
    required this.cardBorder,
    required this.softGreen,
    required this.softGreenBorder,
    required this.divider,
    required this.shadow,
    required this.statusOn,
    required this.statusOnSoft,
    required this.statusOff,
    required this.statusOffSoft,
    required this.statusOffText,
    required this.statusUnknown,
    required this.statusUnknownSoft,
    required this.onStatus,
    required this.artworkOpacity,
  });

  static const light = MachineListTheme(
    primaryGreen: Color(0xFF087A35),
    onPrimaryGreen: Color(0xFFFFFFFF),
    deepGreen: Color(0xFF075C2B),
    darkText: Color(0xFF17221B),
    bodyText: Color(0xFF4F5B53),
    mutedText: Color(0xFF5F6E64),
    pageBackground: Color(0xFFFBFAF5),
    cardSurface: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFE7EEE7),
    softGreen: Color(0xFFEAF5E4),
    softGreenBorder: Color(0xFFDCEBDD),
    divider: Color(0xFFE5E9E5),
    shadow: Color(0x14075C2B),
    statusOn: Color(0xFF087A35),
    statusOnSoft: Color(0xFFE5F5E5),
    statusOff: Color(0xFFE52424),
    statusOffSoft: Color(0xFFFDE9E8),
    statusOffText: Color(0xFFC81D1D),
    statusUnknown: Color(0xFF5F6E64),
    statusUnknownSoft: Color(0xFFF0F2F0),
    onStatus: Color(0xFFFFFFFF),
    artworkOpacity: 1,
  );

  static const dark = MachineListTheme(
    primaryGreen: Color(0xFF087A35),
    onPrimaryGreen: Color(0xFFFFFFFF),
    deepGreen: Color(0xFF86EFAC),
    darkText: Color(0xFFF8FAFC),
    bodyText: Color(0xFFE2E8F0),
    mutedText: Color(0xFFCBD5E1),
    pageBackground: Color(0xFF0F172A),
    cardSurface: Color(0xFF1E293B),
    cardBorder: Color(0xFF475569),
    softGreen: Color(0xFF163A2B),
    softGreenBorder: Color(0xFF2C5540),
    divider: Color(0xFF334155),
    shadow: Color(0x33000000),
    statusOn: Color(0xFF86EFAC),
    statusOnSoft: Color(0xFF163A2B),
    statusOff: Color(0xFFFCA5A5),
    statusOffSoft: Color(0xFF40242E),
    statusOffText: Color(0xFFFCA5A5),
    statusUnknown: Color(0xFFCBD5E1),
    statusUnknownSoft: Color(0xFF334155),
    onStatus: Color(0xFF0F172A),
    artworkOpacity: 0.16,
  );

  static MachineListTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MachineListTheme>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  MachineListTheme copyWith({
    Color? primaryGreen,
    Color? onPrimaryGreen,
    Color? deepGreen,
    Color? darkText,
    Color? bodyText,
    Color? mutedText,
    Color? pageBackground,
    Color? cardSurface,
    Color? cardBorder,
    Color? softGreen,
    Color? softGreenBorder,
    Color? divider,
    Color? shadow,
    Color? statusOn,
    Color? statusOnSoft,
    Color? statusOff,
    Color? statusOffSoft,
    Color? statusOffText,
    Color? statusUnknown,
    Color? statusUnknownSoft,
    Color? onStatus,
    double? artworkOpacity,
  }) => MachineListTheme(
    primaryGreen: primaryGreen ?? this.primaryGreen,
    onPrimaryGreen: onPrimaryGreen ?? this.onPrimaryGreen,
    deepGreen: deepGreen ?? this.deepGreen,
    darkText: darkText ?? this.darkText,
    bodyText: bodyText ?? this.bodyText,
    mutedText: mutedText ?? this.mutedText,
    pageBackground: pageBackground ?? this.pageBackground,
    cardSurface: cardSurface ?? this.cardSurface,
    cardBorder: cardBorder ?? this.cardBorder,
    softGreen: softGreen ?? this.softGreen,
    softGreenBorder: softGreenBorder ?? this.softGreenBorder,
    divider: divider ?? this.divider,
    shadow: shadow ?? this.shadow,
    statusOn: statusOn ?? this.statusOn,
    statusOnSoft: statusOnSoft ?? this.statusOnSoft,
    statusOff: statusOff ?? this.statusOff,
    statusOffSoft: statusOffSoft ?? this.statusOffSoft,
    statusOffText: statusOffText ?? this.statusOffText,
    statusUnknown: statusUnknown ?? this.statusUnknown,
    statusUnknownSoft: statusUnknownSoft ?? this.statusUnknownSoft,
    onStatus: onStatus ?? this.onStatus,
    artworkOpacity: artworkOpacity ?? this.artworkOpacity,
  );

  @override
  MachineListTheme lerp(covariant MachineListTheme? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return MachineListTheme(
      primaryGreen: mix(primaryGreen, other.primaryGreen),
      onPrimaryGreen: mix(onPrimaryGreen, other.onPrimaryGreen),
      deepGreen: mix(deepGreen, other.deepGreen),
      darkText: mix(darkText, other.darkText),
      bodyText: mix(bodyText, other.bodyText),
      mutedText: mix(mutedText, other.mutedText),
      pageBackground: mix(pageBackground, other.pageBackground),
      cardSurface: mix(cardSurface, other.cardSurface),
      cardBorder: mix(cardBorder, other.cardBorder),
      softGreen: mix(softGreen, other.softGreen),
      softGreenBorder: mix(softGreenBorder, other.softGreenBorder),
      divider: mix(divider, other.divider),
      shadow: mix(shadow, other.shadow),
      statusOn: mix(statusOn, other.statusOn),
      statusOnSoft: mix(statusOnSoft, other.statusOnSoft),
      statusOff: mix(statusOff, other.statusOff),
      statusOffSoft: mix(statusOffSoft, other.statusOffSoft),
      statusOffText: mix(statusOffText, other.statusOffText),
      statusUnknown: mix(statusUnknown, other.statusUnknown),
      statusUnknownSoft: mix(statusUnknownSoft, other.statusUnknownSoft),
      onStatus: mix(onStatus, other.onStatus),
      artworkOpacity:
          artworkOpacity + (other.artworkOpacity - artworkOpacity) * t,
    );
  }
}

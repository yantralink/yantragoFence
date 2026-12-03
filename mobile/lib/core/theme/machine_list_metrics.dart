import 'package:flutter/material.dart';

import 'machine_list_theme.dart';

/// Machine Listing screen dimensions (Moraya Agrotech v4, section 3).
class MachineListDims {
  MachineListDims._();

  static const double pagePadding = 16;
  static const double cardPadding = 20;
  static const double sectionGap = 16;
  static const double iconGap = 10;

  static const double cardRadius = 24;
  static const double stripRadius = 18;
  static const double controlRadius = 16;
  static const double pillRadius = 14;

  static const double iconSmall = 20;
  static const double icon = 24;
  static const double iconLarge = 30;
  static const double statusDot = 10;

  static const double avatar = 68;
  static const double greetingMinHeight = 112;
  static const double buttonMinHeight = 52;
  static const double minTouchTarget = 48;

  static const BorderRadius cardBorderRadius = BorderRadius.all(
    Radius.circular(cardRadius),
  );
  static const BorderRadius stripBorderRadius = BorderRadius.all(
    Radius.circular(stripRadius),
  );
  static const BorderRadius controlBorderRadius = BorderRadius.all(
    Radius.circular(controlRadius),
  );
  static const BorderRadius pillBorderRadius = BorderRadius.all(
    Radius.circular(pillRadius),
  );

  /// Subtle card shadow: low blur, low opacity, small vertical offset.
  static List<BoxShadow> cardShadow(MachineListTheme colors) => [
    BoxShadow(color: colors.shadow, blurRadius: 12, offset: const Offset(0, 4)),
  ];
}

/// Machine Listing screen text styles (Moraya Agrotech v4, section 3).
///
/// No custom font is configured in the project, so the platform
/// sans-serif (Roboto on Android) is used as the specification allows.
class MachineListText {
  MachineListText._();

  static TextStyle brandTitle(MachineListTheme c) =>
      TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: c.deepGreen);

  static TextStyle greetingLabel(MachineListTheme c) =>
      TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.bodyText);

  static TextStyle farmerName(MachineListTheme c) => TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w800,
    color: c.deepGreen,
    height: 1.15,
  );

  static TextStyle machineName(MachineListTheme c) => TextStyle(
    fontSize: 21,
    fontWeight: FontWeight.w800,
    color: c.darkText,
    height: 1.2,
  );

  static TextStyle machineId(MachineListTheme c) =>
      TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: c.mutedText);

  static TextStyle sectionLabel(MachineListTheme c) =>
      TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.darkText);

  static TextStyle supporting(MachineListTheme c) =>
      TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: c.bodyText);

  static TextStyle metaLabel(MachineListTheme c) =>
      TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.mutedText);

  static TextStyle metaValue(MachineListTheme c) =>
      TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.darkText);

  static TextStyle summaryTotal(MachineListTheme c) =>
      TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.darkText);

  /// Bold status text (pill label, ON/OFF label, summary counts).
  static TextStyle status(Color color, {double fontSize = 15}) => TextStyle(
    fontSize: fontSize,
    fontWeight: FontWeight.w800,
    color: color,
    letterSpacing: 0.3,
  );

  static TextStyle buttonLabel(MachineListTheme c) => TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    color: c.onPrimaryGreen,
  );

  static TextStyle actionLabel(MachineListTheme c) =>
      TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.deepGreen);
}

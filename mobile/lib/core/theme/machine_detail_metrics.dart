import 'package:flutter/material.dart';

/// Machine Details layout metrics (Moraya Agrotech Machine Details v1,
/// Section 5 sizing guidance).
class MachineDetailDims {
  MachineDetailDims._();

  /// Horizontal screen padding (20–24 range in the spec).
  static const double screenPadding = 20;

  /// Card corner radius (20–24 range in the spec).
  static const double cardRadius = 20;

  /// Card internal padding (16–18 range in the spec).
  static const double cardPadding = 16;

  /// Information-grid gap (12–14 range in the spec).
  static const double gridGap = 12;

  /// Vertical gap between screen sections (16–20 range in the spec).
  static const double sectionGap = 16;

  /// Control button height (58–64 range in the spec).
  static const double controlButtonHeight = 58;

  /// Icon inside an information card (22–26 range in the spec).
  static const double infoIcon = 24;

  /// Major status icon in the hero area (28–36 range in the spec).
  static const double heroIcon = 34;

  /// Icon on the large control buttons.
  static const double controlIcon = 28;

  /// Small decorative icon size used beside supporting text.
  static const double smallIcon = 18;

  /// Hero illustration height behind the header.
  static const double headerArtworkHeight = 120;
}

/// Machine Details text styles, built from the ambient theme so system
/// font scaling keeps working. Weights and sizes follow Section 5 of the
/// specification; Devanagari glyphs come from the platform font
/// (no bundled font — approved decision).
class MachineDetailText {
  MachineDetailText._();

  /// Machine/owner name — 22–24sp bold, deep green tinted by caller.
  static TextStyle name(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 23, fontWeight: FontWeight.w700);

  /// Hero machine status — 28–32sp extra-bold.
  static TextStyle heroStatus(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 30, fontWeight: FontWeight.w800);

  /// Information card title — 15–17sp semi-bold.
  static TextStyle cardTitle(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 16, fontWeight: FontWeight.w600);

  /// Information card value — reduced from the original 22sp bold spec
  /// after farmer feedback: large bold values read as shouting in all
  /// three languages. 18sp semi-bold keeps the hierarchy without the
  /// visual weight.
  static TextStyle cardValue(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 18, fontWeight: FontWeight.w600);

  /// Supporting detail — 13–15sp regular/medium.
  static TextStyle supporting(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 14, fontWeight: FontWeight.w500);

  /// Primary control button label — 18–20sp bold.
  static TextStyle controlButton(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 19, fontWeight: FontWeight.w700);

  /// Schedule/location section title — 17–19sp bold.
  static TextStyle sectionTitle(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 18, fontWeight: FontWeight.w700);

  /// Small status chip label.
  static TextStyle chip(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 13, fontWeight: FontWeight.w600);
}

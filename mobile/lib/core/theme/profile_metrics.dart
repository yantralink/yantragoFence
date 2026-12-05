import 'package:flutter/material.dart';

/// Profile & Splash layout metrics (Profile & Splash UI redesign,
/// Sections 4–6 of the implementation document).
class ProfileDims {
  ProfileDims._();

  /// Horizontal screen padding.
  static const double screenPadding = 16;

  /// Settings/help card corner radius.
  static const double cardRadius = 20;

  /// Settings row minimum height (56–64dp spec range).
  static const double rowMinHeight = 60;

  /// Settings row icon rendered size (24–28dp spec range).
  static const double rowIcon = 26;

  /// Right chevron on settings rows.
  static const double chevron = 22;

  /// Identity avatar radius — compact per the spec.
  static const double avatarRadius = 34;

  /// Profile header band height — shallow banner crop.
  static const double headerBandHeight = 120;

  /// Splash brand mark height (96–128dp spec range).
  static const double splashMarkHeight = 120;

  /// Splash loading indicator size (36–44dp spec range).
  static const double splashLoader = 40;

  /// Splash bottom-field image aspect ratio (576×279 crop).
  static const double splashFieldAspect = 576 / 279;
}

/// Profile & Splash text styles, built from the ambient theme so system
/// font scaling keeps working. Sizes follow Section 4 of the
/// specification; Devanagari glyphs come from the platform font (no
/// bundled font — approved decision, same as Login).
class ProfileText {
  ProfileText._();

  /// Profile screen title — 24–28sp bold, green.
  static TextStyle pageTitle(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 26, fontWeight: FontWeight.w700, height: 1.15);

  /// Section labels — 14–16sp semi-bold.
  static TextStyle sectionLabel(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 15, fontWeight: FontWeight.w600);

  /// Settings row labels — 17–19sp medium/semi-bold.
  static TextStyle rowLabel(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 18, fontWeight: FontWeight.w500, height: 1.25);

  /// Supporting text — 13–15sp.
  static TextStyle supporting(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 14, fontWeight: FontWeight.w400, height: 1.35);

  /// Profile name — 20–22sp bold.
  static TextStyle profileName(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 21, fontWeight: FontWeight.w700, height: 1.2);

  /// Mobile number — 15–17sp regular.
  static TextStyle phone(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 16, fontWeight: FontWeight.w400);

  /// Logout label — 17–18sp bold.
  static TextStyle logout(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 18, fontWeight: FontWeight.w700);

  /// App version — small muted text.
  static TextStyle version(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 13, fontWeight: FontWeight.w400);

  /// Splash wordmark — 34–42sp bold.
  static TextStyle splashWordmark(TextStyle? base) =>
      (base ?? const TextStyle()).copyWith(
        fontSize: 38,
        fontWeight: FontWeight.w700,
        height: 1.1,
      );

  /// Splash tagline — 16–19sp medium.
  static TextStyle splashTagline(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 17, fontWeight: FontWeight.w500);
}

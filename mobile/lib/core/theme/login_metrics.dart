import 'package:flutter/material.dart';

/// Login screen layout metrics (YantraGo Login UI v1, Section 4 sizing
/// guidance).
class LoginDims {
  LoginDims._();

  /// Horizontal screen padding — kept tight so the login card gets
  /// maximum width on narrow phones.
  static const double screenPadding = 14;

  /// Login card corner radius (22–24 range in the spec).
  static const double cardRadius = 24;

  /// Login card internal padding.
  static const double cardPadding = 18;

  /// Input field height (56–60 range in the spec).
  static const double inputHeight = 58;

  /// Input field corner radius (12–14 range in the spec).
  static const double inputRadius = 14;

  /// Login button height (56–60 range in the spec).
  static const double buttonHeight = 58;

  /// Login button corner radius (14–16 range in the spec).
  static const double buttonRadius = 16;

  /// Language chip minimum height (44dp spec floor).
  static const double chipMinHeight = 44;

  /// Icon inside an input field (22–24 range in the spec).
  static const double inputIcon = 24;

  /// Decorative icon on the Login button.
  static const double buttonIcon = 24;

  /// Leaf accent beside the brand title (28–32 spec range).
  static const double brandIcon = 30;

  /// Header artwork aspect ratio (~2.4:1 per the spec).
  static const double artworkAspect = 2.4;
}

/// Login screen text styles, built from the ambient theme so system font
/// scaling keeps working. Sizes follow Section 3 of the specification;
/// Devanagari glyphs come from the platform font (no bundled font —
/// approved decision, same as Machine Details).
class LoginText {
  LoginText._();

  /// YantraGo brand title — 36–40sp bold.
  static TextStyle brandTitle(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 38, fontWeight: FontWeight.w700, height: 1.1);

  /// Smart Fence pill label — 20–24sp bold (white on deep green).
  static TextStyle brandPill(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 22, fontWeight: FontWeight.w700);

  /// Powered-by attribution — 14–16sp regular.
  static TextStyle attribution(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 15, fontWeight: FontWeight.w400);

  /// Login card heading — 24–28sp bold.
  static TextStyle cardHeading(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 26, fontWeight: FontWeight.w700);

  /// Input field labels — 16–18sp semi-bold.
  static TextStyle inputLabel(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 17, fontWeight: FontWeight.w600);

  /// Input values and placeholders — 16–18sp regular.
  static TextStyle inputValue(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 17, fontWeight: FontWeight.w400);

  /// Login button label — 20–22sp bold.
  static TextStyle button(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 21, fontWeight: FontWeight.w700);

  /// Language chips — 15–17sp semi-bold.
  static TextStyle chip(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 16, fontWeight: FontWeight.w600);

  /// Privacy Policy link — 14–16sp medium.
  static TextStyle link(TextStyle? base) => (base ?? const TextStyle())
      .copyWith(fontSize: 15, fontWeight: FontWeight.w500);
}

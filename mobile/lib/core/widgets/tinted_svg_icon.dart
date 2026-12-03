import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Renders a bundled SVG icon with an optional uniform tint.
///
/// Icons are decorative — adjacent text carries the meaning — so they
/// are hidden from screen readers.
///
/// [color] tints the whole icon; leave it null to keep the colors drawn
/// in the asset. The single-color icons draw their strokes with
/// `currentColor`, so theming tints them without flattening inner
/// detail (e.g. hollow white knobs stay white). Multi-color assets
/// ignore `currentColor` entirely.
class TintedSvgIcon extends StatelessWidget {
  final String asset;
  final double size;
  final Color? color;

  const TintedSvgIcon(this.asset, {super.key, required this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final tint = color;
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      excludeFromSemantics: true,
      theme: tint == null ? null : SvgTheme(currentColor: tint),
    );
  }
}

import 'package:flutter/material.dart';

/// Glowing bulb state indicator — restores the familiar bulb signaling
/// from the original telemetry tiles inside the redesigned cards.
///
/// Active: filled bulb in the state color with a soft glow halo (red for
/// fence fault, green for charging). Inactive or unknown: grey outline
/// bulb — never colored, so an unconfirmed state can never masquerade
/// as a live signal.
class DetailGlowBulb extends StatelessWidget {
  /// Null means unknown/inactive — the bulb stays grey and unlit.
  final Color? activeColor;

  /// Spoken state for screen readers when the bulb is the only on-screen
  /// indicator (the card shows no text for that state).
  final String? semanticLabel;

  final double size;

  const DetailGlowBulb({
    super.key,
    this.activeColor,
    this.semanticLabel,
    this.size = 22,
  });

  @override
  Widget build(BuildContext context) {
    final color = activeColor;
    if (color == null) {
      return Icon(
        Icons.lightbulb_outline,
        size: size,
        color: const Color(0xFF98A2B3),
        semanticLabel: semanticLabel,
      );
    }
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.55),
            blurRadius: 10,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Icon(
        Icons.lightbulb,
        size: size,
        color: color,
        semanticLabel: semanticLabel,
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Asset paths from the approved Moraya Agrotech BOLD icon pack
/// (2.8-unit stroke on a 24x24 grid). All strokes use `currentColor`
/// so the same shape can be tinted per machine state.
class MachineDetailAssets {
  MachineDetailAssets._();

  static const String power = 'assets/icons/details/power.svg';
  static const String powerOff = 'assets/icons/details/power-off.svg';
  static const String shieldCheck = 'assets/icons/details/shield-check.svg';
  static const String shieldAlert = 'assets/icons/details/shield-alert.svg';
  static const String batteryFull = 'assets/icons/details/battery-full.svg';
  static const String batteryLow = 'assets/icons/details/battery-low.svg';
  static const String plugZap = 'assets/icons/details/plug-zap.svg';
  static const String cable = 'assets/icons/details/cable.svg';
  static const String signal = 'assets/icons/details/signal.svg';
  static const String zap = 'assets/icons/details/zap.svg';
  static const String clock = 'assets/icons/details/clock.svg';
  static const String pencil = 'assets/icons/details/pencil.svg';
  static const String mapPin = 'assets/icons/details/map-pin.svg';
  static const String arrowLeft = 'assets/icons/details/arrow-left.svg';

  /// Reused from the Machine Listing asset pack, per the specification.
  static const String farmFieldHeader = 'assets/images/farm_field_header.png';
}

/// Renders a BOLD Machine Details icon; [color] tints the stroke so a
/// single asset serves ON/OFF/unknown states.
class MachineDetailIcon extends StatelessWidget {
  final String asset;
  final double size;
  final Color? color;

  const MachineDetailIcon(
    this.asset, {
    super.key,
    this.size = MachineDetailDims.infoIcon,
    this.color,
  });

  @override
  Widget build(BuildContext context) =>
      TintedSvgIcon(asset, size: size, color: color);
}

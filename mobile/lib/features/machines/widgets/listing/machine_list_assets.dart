import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';

/// Asset paths from the approved Moraya Agrotech UI asset pack.
class MachineListAssets {
  MachineListAssets._();

  static const String farmFieldHeader = 'assets/images/farm_field_header.png';
  static const String farmerAvatar = 'assets/images/farmer_avatar.png';

  static const String machineRouter = 'assets/icons/machine_router.svg';
  static const String fenceOn = 'assets/icons/fence_on.svg';
  static const String fenceOff = 'assets/icons/fence_off.svg';
  static const String clock = 'assets/icons/clock.svg';
  static const String locationPin = 'assets/icons/location_pin.svg';
  static const String history = 'assets/icons/history.svg';
  static const String control = 'assets/icons/control.svg';
  static const String chevronRight = 'assets/icons/chevron_right.svg';
  static const String navMachines = 'assets/icons/machines.svg';
  static const String navAlerts = 'assets/icons/alert.svg';
  static const String navAnalytics = 'assets/icons/analytics.svg';
  static const String navProfile = 'assets/icons/profile.svg';
}

/// Renders a supplied SVG icon. Icons are decorative — the adjacent
/// text carries the meaning — so they are hidden from screen readers.
///
/// [color] tints the whole icon; leave it null to keep the colors drawn
/// in the asset (needed for the two-tone machine/controller symbol).
class MachineListIcon extends StatelessWidget {
  final String asset;
  final double size;
  final Color? color;

  const MachineListIcon(
    this.asset, {
    super.key,
    this.size = MachineListDims.icon,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tint = color;
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      excludeFromSemantics: true,
      // The single-color icons draw their strokes with currentColor, so
      // theming tints them without flattening inner detail (the hollow
      // white knobs of the sliders icon stay white). Multi-color assets
      // such as the machine/router symbol ignore currentColor entirely.
      theme: tint == null ? null : SvgTheme(currentColor: tint),
    );
  }
}

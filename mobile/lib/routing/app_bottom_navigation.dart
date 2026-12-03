import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/notifications/widgets/notification_badge.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Bottom navigation bar of the app shell — Machines, Alerts, Analytics,
/// Profile. Presentation only: the shell owns routes and selection.
class AppBottomNavigation extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  const AppBottomNavigation({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  static const double _labelSize = 12;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = MachineListTheme.of(context);
    Widget icon(String asset, {required bool selected}) => MachineListIcon(
      asset,
      color: selected ? colors.deepGreen : colors.mutedText,
    );
    TextStyle label(Color color, FontWeight weight) =>
        TextStyle(fontSize: _labelSize, fontWeight: weight, color: color);
    return NavigationBarTheme(
      data: NavigationBarTheme.of(context).copyWith(
        backgroundColor: colors.cardSurface,
        indicatorColor: colors.softGreen,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? label(colors.deepGreen, FontWeight.w700)
              : label(colors.mutedText, FontWeight.w600),
        ),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
        destinations: [
          NavigationDestination(
            icon: icon(MachineListAssets.navMachines, selected: false),
            selectedIcon: icon(MachineListAssets.navMachines, selected: true),
            label: l10n.navMachines,
          ),
          NavigationDestination(
            icon: NotificationBadge(
              child: icon(MachineListAssets.navAlerts, selected: false),
            ),
            selectedIcon: icon(MachineListAssets.navAlerts, selected: true),
            label: l10n.navAlerts,
          ),
          NavigationDestination(
            icon: icon(MachineListAssets.navAnalytics, selected: false),
            selectedIcon: icon(MachineListAssets.navAnalytics, selected: true),
            label: l10n.navAnalytics,
          ),
          NavigationDestination(
            icon: icon(MachineListAssets.navProfile, selected: false),
            selectedIcon: icon(MachineListAssets.navProfile, selected: true),
            label: l10n.navProfile,
          ),
        ],
      ),
    );
  }
}

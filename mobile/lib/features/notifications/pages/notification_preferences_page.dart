import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/widgets/farm_header_app_bar.dart';
import 'package:yantrago/core/widgets/app_page_body.dart';
import 'package:yantrago/core/widgets/app_section_header.dart';
import 'package:yantrago/core/widgets/app_state_panel.dart';
import 'package:yantrago/core/widgets/app_surface_card.dart';
import 'package:yantrago/features/notifications/providers/notification_provider.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/event_catalog_entry.dart';

/// Notification preferences page — one push toggle per notification type.
///
/// The backend event catalog is the source of truth for which types exist;
/// stored preference rows only carry user overrides. A missing row means
/// enabled, matching the backend default, so accounts without seeded rows
/// (e.g. customer-created users) see the full list instead of an empty
/// screen.
///
/// Per AGENTS.md rule 22: no direct API calls from widgets — go through a provider.
class NotificationPreferencesPage extends ConsumerWidget {
  const NotificationPreferencesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(notificationTypePreferencesProvider);
    final l10n = context.l10n;

    // A failed write must not be silent — the switch snaps back because the
    // stored data is unchanged, so without feedback the user cannot tell the
    // save did not happen.
    ref.listen<AsyncValue<void>>(setPreferenceProvider, (previous, next) {
      if (next is AsyncError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.preferenceUpdateFailed),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });

    return Scaffold(
      backgroundColor: farmPageBackground(context),
      appBar: FarmHeaderAppBar(title: Text(l10n.notificationTitle)),
      body: items.when(
        loading: () => AppStatePanel.loading(message: l10n.loadingPreferences),
        error: (_, __) => AppStatePanel.error(
          message: l10n.preferencesLoadFailed,
          onRetry: () =>
              ref.refresh(notificationTypePreferencesProvider.future),
        ),
        data: (list) {
          if (list.isEmpty) {
            return AppStatePanel.empty(
              title: l10n.noPreferences,
              message: l10n.preferencesEmptyMessage,
              icon: Icons.tune,
              onRetry: () =>
                  ref.refresh(notificationTypePreferencesProvider.future),
            );
          }
          final text = Theme.of(context).textTheme;
          final secondary = Theme.of(context).colorScheme.onSurfaceVariant;
          return AppPageBody(
            scrollable: true,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSectionHeader(title: l10n.notificationTypesSection),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    l10n.notificationTypesInfo,
                    style: text.bodySmall?.copyWith(color: secondary),
                  ),
                ),
                ...list.map((item) => _TypePreferenceTile(item: item)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TypePreferenceTile extends ConsumerWidget {
  final NotificationTypePreferenceItem item;

  const _TypePreferenceTile({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setPref = ref.watch(setPreferenceProvider);
    final isLoading = setPref is AsyncLoading;
    final l10n = context.l10n;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppSurfaceCard(
        child: SwitchListTile(
          title: Text(notificationTypeLabel(l10n, item.entry)),
          value: item.pushEnabled,
          onChanged: isLoading
              ? null
              : (value) {
                  ref
                      .read(setPreferenceProvider.notifier)
                      .setPreference(
                        channel: 'PUSH',
                        alertType: item.entry.eventType,
                        isEnabled: value,
                        pushEnabled: value,
                      );
                },
        ),
      ),
    );
  }
}

/// Localized display label for a catalog entry. Falls back to the backend
/// display name for types added server-side before the app knows them
/// (always-en carve-out, same as other raw backend labels).
String notificationTypeLabel(AppLocalizations l10n, EventCatalogEntry entry) {
  switch (entry.eventType) {
    case 'LOW_BATTERY':
      return l10n.notifTypeLowBattery;
    case 'VOLTAGE_DROP':
      return l10n.notifTypeVoltageDrop;
    case 'GSM_SIGNAL_LOW':
      return l10n.notifTypeGsmSignalLow;
    case 'DEVICE_OFFLINE':
      return l10n.notifTypeDeviceOffline;
    case 'SIM_EXPIRY':
      return l10n.notifTypeSimExpiry;
    case 'EXTERNAL_POWER_LOW':
      return l10n.notifTypeExternalPowerLow;
    case 'LOW_POWER_SHUTDOWN':
      return l10n.notifTypeLowPowerShutdown;
    case 'INTERNAL_BATTERY_LOW':
      return l10n.notifTypeInternalBatteryLow;
    case 'MACHINE_ON':
      return l10n.notifTypeMachineOn;
    case 'MACHINE_OFF':
      return l10n.notifTypeMachineOff;
    case 'COMMAND_FAILED':
      return l10n.notifTypeCommandFailed;
    case 'MACHINE_MOVING':
      return l10n.notifTypeMachineMoving;
    case 'GEOFENCE_BREACH':
      return l10n.notifTypeGeofenceBreach;
    case 'ACC_ON':
      return l10n.notifTypeAccOn;
    case 'MACHINE_CHARGING':
      return l10n.notifTypeMachineCharging;
    case 'FENCE_FAULT':
      return l10n.notifTypeFenceFault;
    case 'SCHEDULED_ON_EXECUTED':
      return l10n.notifTypeScheduledOn;
    case 'SCHEDULED_OFF_EXECUTED':
      return l10n.notifTypeScheduledOff;
    case 'SCHEDULED_COMMAND_FAILED':
      return l10n.notifTypeScheduledFailed;
    case 'SCHEDULED_COMMAND_MISSED':
      return l10n.notifTypeScheduledMissed;
    default:
      return entry.displayName.isNotEmpty ? entry.displayName : entry.eventType;
  }
}

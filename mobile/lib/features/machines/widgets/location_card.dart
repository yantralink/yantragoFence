import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:yantrago/core/theme/app_semantic_colors.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/core/utils/date_utils.dart';
import 'package:yantrago/core/widgets/app_surface_card.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine_location.dart';

/// Coordinates older than this render with the amber stale tone.
///
/// The backend has no GPS-freshness contract — fixes arrive with device
/// packets at device-configured intervals — so this is a display-only
/// heuristic, not device behavior. The exact age text always renders
/// alongside, so no information is hidden; the tone is a coarse hint.
/// 24h matches the farmer mental model of "today's position" vs an old
/// one for machines that are stationary by nature.
const Duration kGpsStaleAfter = Duration(hours: 24);

/// Location card — shows the machine's current GPS location with a BOLD
/// map-pin icon and a reverse-geocoded address. Tapping the card opens
/// the in-app map showing the machine's location.
///
/// Three freshness presentations:
/// - live: blue pin on soft blue surface — fix younger than
///   [kGpsStaleAfter];
/// - stale: amber pin and amber age line — older fix, exact age shown;
/// - unavailable: neutral grey pin presentation when the machine
///   has never reported coordinates.
///
/// If reverse geocoding fails or consent is missing, the raw coordinates
/// are shown — never a fabricated address.
class LocationCard extends ConsumerWidget {
  final String machineId;

  const LocationCard({super.key, required this.machineId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = ref.watch(machineLocationProvider(machineId));
    final address = ref.watch(machineAddressProvider(machineId));

    return AppSurfaceCard(
      child: location.when(
        loading: () => _LoadingLocation(),
        error: (_, __) => _NoLocation(),
        data: (loc) {
          if (loc == null) return _NoLocation();

          return address.when(
            loading: () => _LocationContent(
              location: loc,
              addressLines: <String>[
                '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
              ],
              machineId: machineId,
              isGeocoding: true,
            ),
            error: (_, __) => _LocationContent(
              location: loc,
              addressLines: <String>[
                '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
              ],
              machineId: machineId,
            ),
            data: (addr) {
              final lines = addr != null
                  ? addr.toDetailLines()
                  : <String>[
                      '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
                    ];
              return _LocationContent(
                location: loc,
                addressLines: lines,
                machineId: machineId,
              );
            },
          );
        },
      ),
    );
  }
}

/// The actual content of the location card — icon + address text, tappable.
class _LocationContent extends StatelessWidget {
  final MachineLocation location;
  final List<String> addressLines;
  final String machineId;
  final bool isGeocoding;

  const _LocationContent({
    required this.location,
    required this.addressLines,
    required this.machineId,
    this.isGeocoding = false,
  });

  void _openInAppMap(BuildContext context) {
    context.push('/app/machines/$machineId/location');
  }

  bool get _isStale {
    final recordedAt = location.recordedAt;
    // Unknown age can never be confirmed live — the backend stores
    // recorded_at non-null, so a missing timestamp means malformed or
    // legacy data and must not wear the confident live presentation.
    if (recordedAt == null) return true;
    return DateTime.now().difference(recordedAt) > kGpsStaleAfter;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final detail = MachineDetailTheme.of(context);
    final l10n = context.l10n;
    final stale = _isStale;
    final warningText =
        Theme.of(context).extension<AppSemanticColors>()?.warning ??
        detail.amberAccent;

    return InkWell(
      onTap: () => _openInAppMap(context),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            // BOLD map-pin on a soft surface — blue when live, amber when
            // stale so the farmer sees the difference at a glance.
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: stale
                    ? detail.amberAccent.withValues(alpha: 0.14)
                    : detail.blueSoft,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MachineDetailIcon(
                MachineDetailAssets.mapPin,
                size: 24,
                color: stale ? detail.amberAccent : detail.blueAction,
              ),
            ),
            const SizedBox(width: 12),
            // Address text
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    l10n.currentLocation,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ...addressLines.map(
                    (line) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Text(
                        line, // always-en: coordinates
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  if (location.recordedAt != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      stale
                          ? '${l10n.metricStaleReading} · '
                                '${l10n.updatedAt(relativeTime(l10n, location.recordedAt))}'
                          : l10n.updatedAt(
                              relativeTime(l10n, location.recordedAt),
                            ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: stale ? warningText : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (isGeocoding) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      l10n.resolvingAddress,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Chevron
            Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Shown while location is being fetched.
class _LoadingLocation extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: <Widget>[
          MachineDetailIcon(
            MachineDetailAssets.mapPin,
            size: 24,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      ),
    );
  }
}

/// Shown when no location data is available for the machine.
class _NoLocation extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final detail = MachineDetailTheme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: <Widget>[
          MachineDetailIcon(
            MachineDetailAssets.mapPin,
            size: 24,
            color: detail.statusNeutral,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.l10n.noLocationData,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: detail.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

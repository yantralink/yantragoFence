import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/utils/date_utils.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_metadata_row.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/machine_location.dart';

/// "Last known location" metadata item. Always rendered, including while
/// offline or without GPS, and never labelled as a live position.
/// Requests and consent checks live in providers, not in the card.
class MachineCardLocation extends ConsumerWidget {
  final Machine machine;
  const MachineCardLocation({super.key, required this.machine});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(machineLocationProvider(machine.id))
        .when(
          loading: () => _item(context, context.l10n.loadingLocation),
          error: (_, __) => _item(context, context.l10n.valueNotAvailable),
          data: (location) => location == null
              ? _item(context, context.l10n.valueNotAvailable)
              : _locatedItem(context, ref, location),
        );
  }

  Widget _locatedItem(
    BuildContext context,
    WidgetRef ref,
    MachineLocation location,
  ) {
    final address = ref.watch(machineAddressProvider(machine.id));
    // Riverpod retains the previous value during refresh and after errors,
    // so a stale address is never shown for a new position.
    final resolved = address.isLoading || address.hasError
        ? null
        : address.valueOrNull;
    final lines = resolved?.toShortLines() ?? const <String>[];
    // Never surface raw coordinates: show the resolving hint while the
    // lookup runs, and a neutral placeholder when no address is available
    // (lookup failed or map consent not granted).
    final value = lines.isNotEmpty
        ? lines.join(', ')
        : address.isLoading
        ? context.l10n.resolvingAddress
        : context.l10n.valueNotAvailable;
    final item = _item(context, value);
    return location.recordedAt == null
        ? item
        : Tooltip(
            message: context.l10n.updatedAt(
              relativeTime(context.l10n, location.recordedAt),
            ),
            child: item,
          );
  }

  Widget _item(BuildContext context, String value) => MachineMetadataItem(
    iconAsset: MachineListAssets.locationPin,
    label: context.l10n.lastKnownLocationLabel,
    value: value,
  );
}

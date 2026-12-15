import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/core/utils/date_utils.dart';
import 'package:yantrago/features/machines/widgets/listing/fence_status_strip.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_card_actions.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_metadata_row.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';
import 'package:yantrago/features/machines/widgets/machine_card_location.dart';
import 'package:yantrago/features/machines/widgets/machine_status_labels.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine.dart';

/// Machine card — list item for a machine.
///
/// Status pill, fence strip, dot and shield all follow the device-reported
/// ACC/ignition state; nothing is assumed ON or OFF. Tapping anywhere
/// outside the quick actions opens machine details.
class MachineCard extends StatelessWidget {
  final Machine machine;

  /// Opens machine details (card tap and the primary button).
  final VoidCallback? onTap;
  final VoidCallback? onLocation;
  final VoidCallback? onHistory;
  final VoidCallback? onControl;

  const MachineCard({
    super.key,
    required this.machine,
    this.onTap,
    this.onLocation,
    this.onHistory,
    this.onControl,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: MachineListDims.cardBorderRadius,
        boxShadow: MachineListDims.cardShadow(colors),
      ),
      child: Material(
        color: colors.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: MachineListDims.cardBorderRadius,
          side: BorderSide(color: colors.softGreenBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(MachineListDims.cardPadding),
            child: _content(context),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final l10n = context.l10n;
    final status = machineOnOffStatus(machine);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MachineIdentity(machine: machine, status: status),
        const SizedBox(height: MachineListDims.sectionGap),
        FenceStatusStrip(
          status: status,
          title: l10n.fenceStatusTitle,
          detail: machineStateLabel(l10n, machine),
          stateLabel: _stateLabel(l10n, status),
        ),
        const SizedBox(height: MachineListDims.sectionGap),
        MachineMetadataRow(
          left: MachineMetadataItem(
            iconAsset: MachineListAssets.clock,
            label: l10n.simExpiryLabel,
            value: machine.simExpiryDate == null
                ? l10n.valueNotAvailable
                : AppDateUtils.formatDate(machine.simExpiryDate),
          ),
          right: MachineCardLocation(machine: machine),
        ),
        const SizedBox(height: MachineListDims.sectionGap),
        MachineDetailsButton(label: l10n.viewMachineDetails, onPressed: onTap),
        const SizedBox(height: MachineListDims.sectionGap),
        MachineQuickActions(
          actions: [
            MachineQuickAction(
              iconAsset: MachineListAssets.locationPin,
              label: l10n.quickActionLocation,
              onTap: onLocation,
            ),
            MachineQuickAction(
              iconAsset: MachineListAssets.history,
              label: l10n.quickActionHistory,
              onTap: onHistory,
            ),
            MachineQuickAction(
              iconAsset: MachineListAssets.control,
              label: l10n.quickActionControl,
              onTap: onControl,
            ),
          ],
        ),
      ],
    );
  }
}

String _stateLabel(AppLocalizations l10n, MachineOnOffStatus status) {
  switch (status) {
    case MachineOnOffStatus.on:
      return l10n.fenceStateOn;
    case MachineOnOffStatus.off:
      return l10n.fenceStateOff;
    case MachineOnOffStatus.unknown:
      return '—'; // always-en: neutral placeholder, no ON/OFF claim
  }
}

String _pillLabel(AppLocalizations l10n, MachineOnOffStatus status) {
  switch (status) {
    case MachineOnOffStatus.on:
      return l10n.machinePillOn;
    case MachineOnOffStatus.off:
      return l10n.machinePillOff;
    case MachineOnOffStatus.unknown:
      return l10n.machinePillUnknown;
  }
}

/// Machine name and ID with the status pill aligned right. By design
/// there is no icon before the machine name.
class _MachineIdentity extends StatelessWidget {
  final Machine machine;
  final MachineOnOffStatus status;

  const _MachineIdentity({required this.machine, required this.status});

  static const double _minInlineWidth = 300;
  static const double _maxInlineTextScale = 1.3;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Move the pill below the identity before names or translated labels
      // become squeezed at narrow widths / large accessibility text sizes.
      final stackPill =
          constraints.maxWidth < _minInlineWidth ||
          MediaQuery.textScalerOf(context).scale(1) > _maxInlineTextScale;
      final pill = MachineStatusPill(
        label: _pillLabel(context.l10n, status),
        status: status,
      );
      if (stackPill) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _nameAndId(context),
            const SizedBox(height: MachineListDims.iconGap),
            pill,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _nameAndId(context)),
          const SizedBox(width: MachineListDims.iconGap),
          pill,
        ],
      );
    },
  );

  Widget _nameAndId(BuildContext context) {
    final colors = MachineListTheme.of(context);
    final id = machine.machineId.isNotEmpty
        ? machine.machineId
        : (machine.imei ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(machine.name, style: MachineListText.machineName(colors)),
        if (id.isNotEmpty) ...[
          const SizedBox(height: 2),
          // always-en: machine ID / IMEI
          Text(id, style: MachineListText.machineId(colors)),
        ],
      ],
    );
  }
}

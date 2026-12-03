import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/core/utils/date_utils.dart' as app_date;
import 'package:yantrago/core/widgets/app_page_body.dart';
import 'package:yantrago/core/widgets/app_state_panel.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/features/machines/widgets/details/detail_header.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_hero.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';
import 'package:yantrago/features/machines/widgets/location_card.dart';
import 'package:yantrago/features/machines/widgets/details/detail_info_grid.dart';
import 'package:yantrago/features/machines/widgets/on_off_button.dart';
import 'package:yantrago/features/schedules/providers/schedule_provider.dart';
import 'package:yantrago/features/schedules/widgets/schedule_card.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine.dart';

/// Machine detail page — Moraya Agrotech Machine Details v1 design.
///
/// Per AGENTS.md rule 5: never assume a command succeeded until ACK is
/// received. The ON/OFF buttons request actions; confirmation comes from
/// the device.
///
/// Screen order per the specification: header with back arrow and machine
/// name → status hero → information grid → controls → schedule →
/// location → helper note. The sections below the hero are restyled in
/// Phases 4–6; data sources and behavior are unchanged throughout.
class MachineDetailPage extends ConsumerWidget {
  final String machineId;

  const MachineDetailPage({super.key, required this.machineId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final machineAsync = ref.watch(machineDetailProvider(machineId));
    final l10n = context.l10n;
    final colors = MachineDetailTheme.of(context);

    final m = machineAsync.valueOrNull;
    final status = m == null
        ? MachineOnOffStatus.unknown
        : machineOnOffStatus(m);
    final chipLabel = switch (status) {
      MachineOnOffStatus.on => l10n.fenceStateOn,
      MachineOnOffStatus.off => l10n.fenceStateOff,
      MachineOnOffStatus.unknown => l10n.stateUnknown,
    };

    return Scaffold(
      backgroundColor: colors.pageBackground,
      body: SafeArea(
        child: Column(
          children: [
            MachineDetailHeader(
              name: m?.name ?? l10n.machineDetailsTitle,
              status: status,
              statusLabel: chipLabel,
            ),
            Expanded(
              child: machineAsync.when(
                loading: () =>
                    AppStatePanel.loading(message: l10n.loadingMachine),
                error: (_, __) =>
                    AppStatePanel.error(message: l10n.machineLoadFailed),
                data: (machine) => RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(machineDetailProvider(machineId));
                    ref.invalidate(machineTelemetryProvider(machineId));
                    ref.invalidate(machineLocationProvider(machineId));
                    ref.invalidate(machineAddressProvider(machineId));
                    ref.invalidate(machineScheduleProvider(machineId));
                    await Future.wait([
                      ref.read(machineDetailProvider(machineId).future),
                      ref.read(machineTelemetryProvider(machineId).future),
                      ref.read(machineLocationProvider(machineId).future),
                    ]);
                  },
                  child: AppPageBody(
                    scrollable: true,
                    padding: const EdgeInsets.fromLTRB(
                      MachineDetailDims.screenPadding,
                      4,
                      MachineDetailDims.screenPadding,
                      24,
                    ),
                    safeArea: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _heroFor(context, machine),
                        const SizedBox(height: MachineDetailDims.sectionGap),
                        MachineDetailInfoGrid(machine: machine),
                        const SizedBox(height: MachineDetailDims.sectionGap),
                        OnOffButton(
                          machineId: machine.id,
                          imei: machine.imei ?? '',
                        ),
                        const SizedBox(height: MachineDetailDims.sectionGap),
                        ScheduleCard(machineId: machine.id),
                        const SizedBox(height: MachineDetailDims.sectionGap),
                        LocationCard(machineId: machine.id),
                        const SizedBox(height: 12),
                        Center(
                          child: Text(
                            l10n.machineStateConfirmationNote,
                            textAlign: TextAlign.center,
                            style: MachineDetailText.supporting(
                              Theme.of(context).textTheme.bodySmall,
                            ).copyWith(color: colors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroFor(BuildContext context, Machine machine) {
    final l10n = context.l10n;
    final status = machineOnOffStatus(machine);
    final statusText = switch (status) {
      MachineOnOffStatus.on => l10n.machineRunning,
      MachineOnOffStatus.off => l10n.machineStopped,
      MachineOnOffStatus.unknown => l10n.detailStatusUnavailable,
    };
    final seen = machine.lastSeenAt;
    final lastUpdate = seen == null
        ? '${l10n.lastConnectedLabel}: ${l10n.valueNotAvailable}'
        : '${l10n.lastConnectedLabel}: ${app_date.relativeTime(l10n, seen)}';
    return MachineStatusHero(
      status: status,
      statusText: statusText,
      lastUpdateText: lastUpdate,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/utils/external_battery_mapper.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/providers/effective_telemetry.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/features/machines/widgets/details/detail_glow_bulb.dart';
import 'package:yantrago/features/machines/widgets/details/detail_info_card.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_style.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine.dart';

/// Fence fault state shown by the bulb. Independent of machine power
/// state — a machine can be ON while the fence has a fault.
enum FenceFaultState { fault, healthy, unknown }

/// Fence fault state from the backend's input-driven pulse-timeout
/// machine (docs/FENCE_FAULT_AC_INPUT_DESIGN.md). Null means no data
/// yet — the device never reported an input event — which is honestly
/// "unknown", never healthy.
FenceFaultState fenceFaultState(bool? fenceFaultActive) {
  if (fenceFaultActive == null) return FenceFaultState.unknown;
  return fenceFaultActive ? FenceFaultState.fault : FenceFaultState.healthy;
}

/// Charging state from the backend's AC-input edge machine:
/// 'ON' charges, 'OFF' does not, anything else (null/'UNKNOWN') is
/// honestly no-data — the bulb stays unlit with the no-report line.
bool? chargingState(String? inputChargingState) {
  if (inputChargingState == null) return null;
  return switch (inputChargingState) {
    'ON' => true,
    'OFF' => false,
    _ => null,
  };
}

/// The six information cards of the Machine Details screen: machine
/// status, battery, charging, fence fault, device signal and voltage.
///
/// Uses the same REST + live-socket merge as the former telemetry grid:
/// the REST snapshot is the base, live frames override individual fields
/// only when they are fresh (received within 5 minutes) and not older
/// than the REST measurement. Missing values render as unavailable —
/// never fabricated zeros.
class MachineDetailInfoGrid extends ConsumerWidget {
  final Machine machine;

  const MachineDetailInfoGrid({super.key, required this.machine});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetry = effectiveTelemetry(
      machine: machine,
      telemetryAsync: ref.watch(machineTelemetryProvider(machine.id)),
      liveTelemetry: ref.watch(telemetrySocketProvider(machine.id)),
    );

    final l10n = context.l10n;
    final colors = MachineDetailTheme.of(context);
    // Machine status follows the merged ACC/ignition value — the same
    // effective telemetry the hero reads, so both always agree.
    final status = machineOnOffStatus(
      machine,
      liveIgnitionOn: telemetry.ignitionOn,
    );
    final style = DetailStatusStyle.of(context, status);
    final fault = fenceFaultState(telemetry.fenceFaultActive);
    final charging = chargingState(telemetry.inputChargingState);
    // Battery means the machine's external battery, derived from the
    // 0x94 voltage report through the documented lead-acid window —
    // exactly what the former battery tile showed. The internal battery
    // percentage is the device's own battery, not a percentage of the
    // fence battery.
    final batteryPct = voltageToExternalBatteryPct(telemetry.voltage);

    final cards = <Widget>[
      // 1. Machine status — follows the reported ACC/ignition state only.
      DetailInfoCard(
        iconAsset: style.powerAsset,
        iconColor: style.strong,
        label: l10n.metricLabelMachineStatus,
        value: switch (status) {
          MachineOnOffStatus.on => l10n.fenceStateOn,
          MachineOnOffStatus.off => l10n.fenceStateOff,
          MachineOnOffStatus.unknown => l10n.stateUnknown,
        },
        valueColor: style.strong,
        valueEmphasized: true,
      ),
      // 2. Battery — approximate percentage from the backend. The
      // percentage is the card's only content: zone descriptions were
      // removed per the UI refinement so the value reads on its own.
      DetailInfoCard(
        iconAsset: batteryPct != null && batteryPct < kExternalBatteryLowPct
            ? MachineDetailAssets.batteryLow
            : MachineDetailAssets.batteryFull,
        iconColor: batteryPct != null && batteryPct < kExternalBatteryLowPct
            ? colors.statusOff
            : colors.blueAction,
        label: l10n.metricLabelBattery,
        value: batteryPct == null ? l10n.valueNotAvailable : '$batteryPct%',
        valueColor: colors.textPrimary,
        valueEmphasized: true,
      ),
      // 3. Charging status — AC-input state machine, else honest.
      DetailInfoCard(
        iconAsset: MachineDetailAssets.plugZap,
        iconColor: charging == true ? colors.tealAccent : colors.statusNeutral,
        label: l10n.metricLabelChargingStatus,
        value: null,
        valueColor: colors.textPrimary,
        valueEmphasized: true,
        detail: charging == null ? l10n.metricNoReport : null,
        trailing: DetailGlowBulb(
          size: MachineDetailDims.statusBulb,
          activeColor: charging == true ? colors.statusOn : null,
          semanticLabel: switch (charging) {
            true => l10n.batteryCharging,
            false => l10n.batteryNotCharging,
            null => null,
          },
        ),
      ),
      // 4. Fence fault — independent of machine power state.
      DetailInfoCard(
        iconAsset: switch (fault) {
          FenceFaultState.fault => MachineDetailAssets.shieldAlert,
          _ => MachineDetailAssets.shieldCheck,
        },
        iconColor: switch (fault) {
          FenceFaultState.fault => colors.statusOff,
          FenceFaultState.healthy => colors.statusOn,
          FenceFaultState.unknown => colors.statusNeutral,
        },
        label: l10n.metricLabelFenceFault,
        value: null,
        valueColor: colors.textPrimary,
        valueEmphasized: true,
        detail: fault == FenceFaultState.unknown ? l10n.metricNoReport : null,
        trailing: DetailGlowBulb(
          size: MachineDetailDims.statusBulb,
          activeColor: fault == FenceFaultState.fault ? colors.statusOff : null,
          semanticLabel: switch (fault) {
            FenceFaultState.fault => l10n.detailFaultPresent,
            FenceFaultState.healthy => l10n.detailNoFault,
            FenceFaultState.unknown => null,
          },
        ),
      ),
      // 5. Device signal — BR05 coarse 0–4 scale, existing thresholds.
      _signalCard(context, telemetry.gsmSignal),
      // 6. Voltage — actual reading, two decimals, or honest unavailable.
      DetailInfoCard(
        iconAsset: MachineDetailAssets.zap,
        iconColor: telemetry.voltage == null
            ? colors.statusNeutral
            : colors.amberAccent,
        label: l10n.metricLabelVoltage,
        value: telemetry.voltage == null
            ? l10n.valueNotAvailable
            : '${telemetry.voltage!.toStringAsFixed(2)} V',
        valueColor: colors.textPrimary,
        valueEmphasized: true,
        detail: telemetry.voltage == null ? l10n.metricNoReport : null,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // Stack to one column when narrow or when text scaling is large.
        final bool narrow =
            constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(14) > 18;
        // Pair cards into rows unless narrow; a single card is its own row.
        final rows = <Widget>[
          if (narrow)
            ...cards
          else
            for (var i = 0; i < cards.length; i += 2)
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: cards[i]),
                  const SizedBox(width: MachineDetailDims.gridGap),
                  Expanded(child: cards[i + 1]),
                ],
              ),
        ];
        // Equal flex under IntrinsicHeight sizes every row to the tallest
        // one, so all six cards share one width and one height.
        return IntrinsicHeight(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final row in rows) ...[
                Expanded(child: row),
                if (row != rows.last)
                  const SizedBox(height: MachineDetailDims.gridGap),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _signalCard(BuildContext context, int? signal) {
    final l10n = context.l10n;
    final colors = MachineDetailTheme.of(context);
    if (signal == null) {
      return DetailInfoCard(
        iconAsset: MachineDetailAssets.signal,
        iconColor: colors.statusNeutral,
        label: l10n.metricLabelDeviceSignal,
        value: l10n.valueNotAvailable,
        valueColor: colors.textPrimary,
        valueEmphasized: true,
        detail: l10n.metricNoReport,
      );
    }
    // BR05 GSM signal level is 0–4 (coarse enum, not dBm). Thresholds
    // are the existing app thresholds — not invented for this screen.
    final tone = signal >= 3
        ? colors.statusOn
        : signal >= 2
        ? colors.amberAccent
        : signal >= 1
        ? colors.statusOff
        : colors.statusNeutral;
    return DetailInfoCard(
      iconAsset: MachineDetailAssets.signal,
      iconColor: tone,
      label: l10n.metricLabelDeviceSignal,
      value: '$signal/4',
      valueColor: colors.textPrimary,
      valueEmphasized: true,
    );
  }
}

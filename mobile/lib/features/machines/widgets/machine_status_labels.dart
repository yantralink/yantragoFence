import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

/// Localized machine status/state labels shared by the machine list card
/// and the machine info card on the detail page.
///
/// Widget layer helper — the [Machine] model keeps raw status/fencingState
/// codes; only the user-facing badge/label is translated.

/// Badge label for the machine's connectivity/status.
String machineStatusLabel(AppLocalizations l10n, Machine m) {
  if (m.isFault) return l10n.statusFault;
  if (m.isOnlineStatus) return l10n.statusOnline;
  if (m.isInStock) return l10n.statusInStock;
  return l10n.statusOffline;
}

/// Descriptive state line under the machine card header.
///
/// The ACC freshness rule matches machineOnOffStatus: a value older
/// than the freshness window, or one never timestamped, must not be
/// described as running/stopped — otherwise the detail line would
/// contradict the UNKNOWN pill on the same card.
String machineStateLabel(AppLocalizations l10n, Machine m) {
  if (m.isFault) return l10n.stateFaultReported;
  if (m.ignitionOn != null && isAccFresh(m.ignitionUpdatedAt)) {
    return m.ignitionOn!
        ? l10n.stateFenceOnConfirmed
        : l10n.stateFenceOffConfirmed;
  }
  if (m.isInStock) return l10n.statusInStock;
  return l10n.stateUnknown;
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/machines/widgets/details/detail_control_button.dart';
import 'package:yantrago/l10n/l10n.dart';

/// ON/OFF controls — send fencing ON/OFF commands to a machine.
///
/// Per AGENTS.md rule 5: never assume a command succeeded until ACK is
/// received. Per AGENTS.md rule 6: all commands must be auditable.
///
/// The ON/OFF colors describe the action being requested, not the
/// resulting machine state. The snackbar confirms the command was sent
/// and is awaiting acknowledgement; it never claims success. While a
/// command is in flight both controls are disabled and the tapped one
/// shows a pending indicator, so repeated taps are impossible.
class OnOffButton extends ConsumerStatefulWidget {
  final String machineId;
  final String imei;

  const OnOffButton({super.key, required this.machineId, required this.imei});

  @override
  ConsumerState<OnOffButton> createState() => _OnOffButtonState();
}

class _OnOffButtonState extends ConsumerState<OnOffButton> {
  /// The command type currently in flight, if any — the tapped control
  /// spins while both stay disabled until the send completes.
  String? _pendingCommand;

  Future<void> _sendCommand(String commandType) async {
    setState(() => _pendingCommand = commandType);
    try {
      await ref
          .read(commandProvider.notifier)
          .sendCommand(
            machineId: widget.machineId,
            imei: widget.imei,
            commandType: commandType,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.commandSentAwaitingAck)),
        );
      }
    } on CommandInProgressException {
      // 409 COMMAND_IN_PROGRESS — distinct localized message, never raw error text.
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.commandInProgress)));
      }
    } catch (_) {
      if (mounted) {
        final ColorScheme colors = Theme.of(context).colorScheme;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.commandSendFailed),
            backgroundColor: colors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pendingCommand = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sending = _pendingCommand != null;
    return Row(
      children: <Widget>[
        Expanded(
          child: DetailControlButton.turnOn(
            context,
            label: l10n.actionTurnOn,
            pending: _pendingCommand == 'FENCING_ON',
            onPressed: sending ? null : () => _sendCommand('FENCING_ON'),
          ),
        ),
        const SizedBox(width: MachineDetailDims.gridGap),
        Expanded(
          child: DetailControlButton.turnOff(
            context,
            label: l10n.actionTurnOff,
            pending: _pendingCommand == 'FENCING_OFF',
            onPressed: sending ? null : () => _sendCommand('FENCING_OFF'),
          ),
        ),
      ],
    );
  }
}

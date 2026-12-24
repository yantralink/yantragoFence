import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Dismissible optional-update prompt.
///
/// Every form of dismissal — Later, tap-outside, Back — counts as a
/// dismissal and starts the reminder cooldown; the caller is responsible
/// for that recording via [UpdateGateController.dismissOptional]. This
/// widget only wires the buttons.
class UpdateAvailableDialog extends ConsumerWidget {
  const UpdateAvailableDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final gate = ref.watch(updateGateProvider);

    return AlertDialog(
      icon: const Icon(Icons.system_update_alt),
      title: Text(
        gate.launchFailed ? l10n.updateFailedTitle : l10n.updateAvailableTitle,
        textAlign: TextAlign.center,
      ),
      content: Text(
        gate.launchFailed
            ? l10n.updateFailedMessage
            : l10n.updateAvailableMessage,
        textAlign: TextAlign.center,
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.updateActionLater),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop(true);
            ref.read(updateGateProvider.notifier).launchOptionalUpdate();
          },
          child: Text(l10n.updateActionUpdate),
        ),
      ],
    );
  }
}

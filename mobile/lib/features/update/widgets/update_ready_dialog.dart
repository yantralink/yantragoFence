import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/l10n/l10n.dart';

/// "Update ready — restart to finish" prompt for completed flexible
/// downloads. Dismissible: the user committed to the update but chooses
/// when the restart happens; the download stays pending either way.
class UpdateReadyDialog extends ConsumerWidget {
  const UpdateReadyDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;

    return AlertDialog(
      icon: const Icon(Icons.system_update_alt),
      title: Text(l10n.updateReadyTitle, textAlign: TextAlign.center),
      content: Text(l10n.updateReadyMessage, textAlign: TextAlign.center),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.updateActionLater),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop(true);
            ref.read(updateGateProvider.notifier).completeFlexibleInstall();
          },
          child: Text(l10n.updateActionRestart),
        ),
      ],
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/theme/profile_theme.dart';
import 'package:yantrago/core/update/update_decision.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Full-screen mandatory update gate.
///
/// This is the ONLY mandatory guard and it is a real route, not a
/// dismissible modal — per the plan, Android Back must not reveal protected
/// screens, so the page swallows back navigation. Exiting the app entirely
/// stays possible (we never trap the user inside the process).
///
/// While the gate is up it listens for realtime Remote Config updates, so a
/// policy rollback clears the gate without the user doing anything. Expiry
/// itself is scheduled by the controller.
class UpdateRequiredPage extends ConsumerStatefulWidget {
  const UpdateRequiredPage({super.key});

  @override
  ConsumerState<UpdateRequiredPage> createState() => _UpdateRequiredPageState();
}

class _UpdateRequiredPageState extends ConsumerState<UpdateRequiredPage>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _rollbackSubscription;

  /// Auto-resume happens exactly once per foreground entry. A cancellation
  /// leaves the gate with its manual buttons — the plan forbids relaunch
  /// loops, so nothing re-fires until the app next returns from background.
  bool _autoResumeAttempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Rollback listener — active exactly as long as the gate is mounted.
    try {
      final source = ref.read(remoteConfigSourceProvider);
      _rollbackSubscription = source.configUpdates.listen((_) {
        if (!mounted) return;
        unawaited(ref.read(updateGateProvider.notifier).check());
      });
    } catch (_) {
      // Realtime updates are best-effort; expiry and manual retry still apply.
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoResume());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rollbackSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Next foreground entry is a fresh entry — re-arm the one-shot.
      _autoResumeAttempted = false;
    } else if (state == AppLifecycleState.resumed) {
      _maybeAutoResume();
    }
  }

  /// Plan 4.1.2: an interrupted immediate update resumes on foreground
  /// entry — without a tap. Google owns the flow once it appears; if the
  /// user cancels, control returns here and the gate simply stays.
  void _maybeAutoResume() {
    if (_autoResumeAttempted || !mounted) return;
    final decision = ref.read(updateGateProvider).decision;
    if (decision?.reason != UpdateReason.inProgressResume) return;
    _autoResumeAttempted = true;
    unawaited(ref.read(updateGateProvider.notifier).launchImmediateUpdate());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = ProfileTheme.of(context);
    final gate = ref.watch(updateGateProvider);
    final text = Theme.of(context).textTheme;

    return PopScope(
      // Back must not reveal protected screens behind the gate.
      canPop: false,
      child: Scaffold(
        backgroundColor: colors.splashBackgroundTop,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.system_update_alt,
                    size: 72,
                    color: colors.primaryGreen,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    gate.launchFailed
                        ? l10n.updateFailedTitle
                        : l10n.updateRequiredTitle,
                    textAlign: TextAlign.center,
                    style: text.headlineSmall?.copyWith(
                      color: colors.deepGreen,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    gate.launchFailed
                        ? l10n.updateFailedMessage
                        : l10n.updateRequiredMessage,
                    textAlign: TextAlign.center,
                    style: text.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: gate.checking
                          ? null
                          : () => ref
                                .read(updateGateProvider.notifier)
                                .launchImmediateUpdate(),
                      child: Text(
                        gate.launchFailed
                            ? l10n.retry
                            : l10n.updateActionUpdateNow,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: gate.checking
                          ? null
                          : () => ref.read(updateGateProvider.notifier).check(),
                      child: gate.checking
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l10n.updateActionCheckAgain),
                    ),
                  ),
                  // Plan copy table: installation failure offers the store
                  // as the alternative path forward — never a dead end.
                  if (gate.launchFailed) ...<Widget>[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: () => ref
                            .read(updateGateProvider.notifier)
                            .openStoreListing(),
                        child: Text(l10n.updateActionOpenPlay),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/services/map_consent_service.dart';
import 'package:yantrago/core/update/update_platform.dart';
import 'package:yantrago/core/update/update_provider.dart';
import 'package:yantrago/core/widgets/app_state_panel.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/auth/providers/password_reset_provider.dart';
import 'package:yantrago/features/auth/pages/forgot_password_page.dart';
import 'package:yantrago/features/auth/pages/new_password_page.dart';
import 'package:yantrago/features/auth/pages/otp_verification_page.dart';
import 'package:yantrago/features/auth/pages/splash_page.dart';
import 'package:yantrago/features/auth/pages/login_page.dart';
import 'package:yantrago/features/auth/pages/set_password_page.dart';
import 'package:yantrago/features/commands/pages/command_history_page.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/machines/pages/machine_list_page.dart';
import 'package:yantrago/features/machines/pages/machine_detail_page.dart';
import 'package:yantrago/features/machines/pages/machine_location_map_page.dart';
import 'package:yantrago/features/schedules/pages/schedule_edit_page.dart';
import 'package:yantrago/features/alerts/pages/alert_detail_page.dart';
import 'package:yantrago/features/alerts/pages/alerts_page.dart';
import 'package:yantrago/features/analytics/pages/analytics_page.dart';
import 'package:yantrago/features/notifications/pages/notification_detail_page.dart';
import 'package:yantrago/features/notifications/pages/notification_preferences_page.dart';
import 'package:yantrago/features/notifications/providers/notification_socket_provider.dart';
import 'package:yantrago/features/profile/pages/profile_page.dart';
import 'package:yantrago/features/profile/pages/account_details_page.dart';
import 'package:yantrago/features/profile/pages/language_settings_page.dart';
import 'package:yantrago/features/profile/pages/theft_protection_settings_page.dart';
import 'package:yantrago/features/update/pages/update_required_page.dart';
import 'package:yantrago/features/update/widgets/update_available_dialog.dart';
import 'package:yantrago/features/update/widgets/update_ready_dialog.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/routing/app_bottom_navigation.dart';

/// Computes the authentication redirect for a location.
///
/// Kept pure so the mandatory-password routing rules are unit-testable
/// without building the production shell and every page beneath it.
String? authRedirect(AuthState authState, String matchedLocation) {
  final goingToLogin = matchedLocation == '/login';
  final recovery =
      matchedLocation == '/forgot-password' ||
      matchedLocation == '/forgot-password/verify' ||
      matchedLocation == '/forgot-password/reset';
  final goingToSplash = matchedLocation == '/splash';
  final goingToSetPassword = matchedLocation == '/set-password';
  if (authState is AuthInitial || authState is AuthLoading) {
    return goingToSplash ? null : '/splash';
  }
  if (authState is Authenticated && authState.mustChangePassword) {
    return goingToSetPassword ? null : '/set-password';
  }
  if (goingToSplash) return null;
  if (authState is! Authenticated) {
    return goingToLogin || recovery ? null : '/login';
  }
  if (goingToSetPassword || goingToLogin || recovery) {
    return '/app/machines';
  }
  return null;
}

/// Redirect combining the mandatory update gate with authentication.
///
/// The gate wins over EVERYTHING — splash timers, login, password reset,
/// deep links and notification navigation — because an enforced-outdated
/// build must not reach any protected screen. When the gate releases while
/// the user sits on it, they are sent to /splash so the auth state machine
/// re-resolves from scratch: mandatory password changes are preserved and
/// stale deep links are never replayed. Kept pure for unit tests.
String? updateAwareRedirect(
  UpdateGateState gate,
  AuthState authState,
  String matchedLocation,
) {
  const gatePath = '/update-required';
  final onGate = matchedLocation == gatePath;
  if (gate.isRequiredActive) {
    return onGate ? null : gatePath;
  }
  if (onGate) return '/splash';
  return authRedirect(authState, matchedLocation);
}

/// App router — GoRouter with auth guards.
///
/// Per AGENTS.md rule 9: sensitive operations require authorization.
/// Routes under /app require authentication; /login is public.
///
/// IMPORTANT: We do NOT watch authStateProvider here (that would rebuild
/// the entire GoRouter on every state change, causing an infinite reload
/// loop). Instead, we use refreshListenable to trigger re-evaluation of
/// the redirect, and read authState inside the redirect callback.
final goRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: _RouterRefreshListenable(ref),
    redirect: (context, state) {
      // Read (not watch) auth and gate state inside the redirect.
      return updateAwareRedirect(
        ref.read(updateGateProvider),
        ref.read(authStateProvider),
        state.matchedLocation,
      );
    },
    routes: [
      GoRoute(path: '/splash', builder: (context, state) => const SplashPage()),
      GoRoute(path: '/login', builder: (context, state) => const LoginPage()),
      GoRoute(
        path: '/forgot-password',
        builder: (_, _) => const ForgotPasswordPage(),
      ),
      GoRoute(
        path: '/forgot-password/verify',
        redirect: (_, _) => ref.read(passwordResetProvider).maskedPhone == null
            ? '/forgot-password'
            : null,
        builder: (_, _) => const OtpVerificationPage(),
      ),
      GoRoute(
        path: '/forgot-password/reset',
        redirect: (_, _) {
          final s = ref.read(passwordResetProvider);
          return s.resetReady || s.success ? null : '/forgot-password';
        },
        builder: (_, _) => const NewPasswordPage(),
      ),
      GoRoute(
        path: '/set-password',
        builder: (context, state) => const SetPasswordPage(),
      ),
      GoRoute(
        path: '/update-required',
        builder: (context, state) => const UpdateRequiredPage(),
      ),
      ShellRoute(
        builder: (context, state, child) => _AppShell(child: child),
        routes: [
          GoRoute(
            path: '/app/machines',
            builder: (context, state) => const MachineListPage(),
          ),
          GoRoute(
            path: '/app/machines/:id',
            builder: (context, state) =>
                MachineDetailPage(machineId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/machines/:id/commands',
            builder: (context, state) =>
                CommandHistoryPage(machineId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/machines/:id/location',
            builder: (context, state) =>
                MachineLocationMapPage(machineId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/machines/:id/schedule',
            builder: (context, state) =>
                ScheduleEditPage(machineId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/alerts',
            builder: (context, state) => const AlertsPage(),
          ),
          GoRoute(
            path: '/app/alerts/:id',
            builder: (context, state) =>
                AlertDetailPage(alertId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/app/notifications',
            builder: (context, state) => const AlertsPage(),
          ),
          GoRoute(
            path: '/app/analytics',
            builder: (context, state) => const AnalyticsPage(),
          ),
          GoRoute(
            path: '/app/notifications/preferences',
            builder: (context, state) => const NotificationPreferencesPage(),
          ),
          GoRoute(
            path: '/app/notifications/:id',
            builder: (context, state) => NotificationDetailPage(
              notificationId: state.pathParameters['id']!,
            ),
          ),
          GoRoute(
            path: '/app/profile',
            builder: (context, state) => const ProfilePage(),
          ),
          GoRoute(
            path: '/app/profile/account',
            builder: (context, state) => const AccountDetailsPage(),
          ),
          GoRoute(
            path: '/app/profile/language',
            builder: (context, state) => const LanguageSettingsPage(),
          ),
          GoRoute(
            path: '/app/profile/theft-protection',
            builder: (context, state) => const TheftProtectionSettingsPage(),
          ),
          GoRoute(
            path: '/app/profile/commands',
            builder: (context, state) => const CommandHistoryPage(),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: Text(context.l10n.errorPageNotFound)),
      body: AppStatePanel.error(
        message: context.l10n.errorMessagePageNotFound(state.matchedLocation),
        onRetry: () => context.go('/app/machines'),
      ),
    ),
  );
});

/// Triggers redirect re-evaluation on auth changes and on update-gate
/// decisions. Gate notifications fire only when the required/optional
/// posture actually changes — checking-flag flaps must not churn the
/// router.
class _RouterRefreshListenable extends ChangeNotifier {
  _RouterRefreshListenable(Ref ref) {
    ref.listen<AuthState>(authStateProvider, (_, __) {
      notifyListeners();
    });
    ref.listen<UpdateGateState>(updateGateProvider, (previous, next) {
      final wasRequired = previous?.isRequiredActive ?? false;
      if (wasRequired != next.isRequiredActive ||
          previous?.decision == null && next.decision != null) {
        notifyListeners();
      }
    });
  }
}

/// App shell with bottom navigation bar.
class _AppShell extends ConsumerStatefulWidget {
  final Widget child;

  const _AppShell({required this.child});

  static const _routes = [
    '/app/machines',
    '/app/alerts',
    '/app/analytics',
    '/app/profile',
  ];

  @override
  ConsumerState<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<_AppShell> {
  /// Guards the post-login map consent prompt so it is shown at most
  /// once per authenticated session.
  bool _mapConsentPrompted = false;

  /// Dedupe for the optional update prompt — one presentation per offered
  /// build per session; the persisted dismissal covers cross-session.
  int? _optionalPromptedBuild;
  bool _optionalDialogOpen = false;

  /// The restart prompt for a completed flexible download is shown at most
  /// once per session — the download stays pending, so a Later is not a
  /// refusal, only a delay.
  bool _readyPrompted = false;
  bool _readyDialogOpen = false;

  /// Routes where the optional prompt may appear — stable tab-level
  /// screens only, never detail pages, forms or command flows.
  static const _stableRoutes = {
    '/app/machines',
    '/app/alerts',
    '/app/notifications',
    '/app/analytics',
    '/app/profile',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybePromptMapConsent();
      _maybeShowReadyDialog();
      _maybeShowOptionalUpdate();
    });
  }

  /// Shared presentation conditions for non-blocking update prompts:
  /// authenticated, consent settled, no outstanding command, stable tab
  /// route. Missing the moment is the safe direction — the next resume
  /// re-check offers it again.
  bool _canPresentUpdatePrompt() {
    if (!mounted) return false;
    if (ref.read(currentUserProvider) == null) return false;
    // The consent prompt wins; update prompts must not stack on it.
    if (ref.read(mapConsentProvider).valueOrNull == MapConsent.undecided) {
      return false;
    }
    // Plan rule 4.1.7: never prompt over an outstanding control operation —
    // defer until the command lifecycle reaches a safe point. The command
    // listener below re-arms presentation when the pending flag clears.
    if (ref.read(commandProvider).pending) return false;
    final location = GoRouterState.of(context).matchedLocation;
    return _stableRoutes.contains(location);
  }

  /// Presents the optional update dialog when every condition holds.
  void _maybeShowOptionalUpdate() {
    if (_optionalDialogOpen || _readyDialogOpen || !mounted) return;
    final gate = ref.read(updateGateProvider);
    if (!gate.isOptionalPresentable) return;
    final offered = gate.decision?.offeredBuild;
    if (offered == null || _optionalPromptedBuild == offered) return;
    if (!_canPresentUpdatePrompt()) return;
    _optionalPromptedBuild = offered;
    _optionalDialogOpen = true;
    showDialog<bool>(
      context: context,
      builder: (_) => const UpdateAvailableDialog(),
    ).then((accepted) {
      _optionalDialogOpen = false;
      if (!mounted) return;
      // Any dismissal — Later, tap-outside, Back — starts the cooldown.
      // An accepted update does not.
      if (accepted != true) {
        ref.read(updateGateProvider.notifier).dismissOptional();
      }
    });
  }

  /// Presents the restart prompt for a completed flexible download. Once
  /// per session per the plan — the user chose to update; the restart
  /// timing is theirs. Priority over the optional prompt: a committed
  /// download matters more than a recommendation.
  void _maybeShowReadyDialog() {
    if (_readyDialogOpen || _optionalDialogOpen || !mounted) return;
    if (_readyPrompted) return;
    final gate = ref.read(updateGateProvider);
    if (!gate.flexibleReadyToInstall) return;
    if (!_canPresentUpdatePrompt()) return;
    _readyPrompted = true;
    _readyDialogOpen = true;
    showDialog<bool>(
      context: context,
      builder: (_) => const UpdateReadyDialog(),
    ).then((_) {
      _readyDialogOpen = false;
    });
  }

  int _currentIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    // /app/notifications maps to the Alerts tab (inbox view)
    final normalizedLocation = location.startsWith('/app/notifications')
        ? '/app/alerts'
        : location;
    for (int i = 0; i < _AppShell._routes.length; i++) {
      if (normalizedLocation.startsWith(_AppShell._routes[i])) return i;
    }
    return 0;
  }

  /// SEC-15: ask for map/geocoding consent right after login instead of
  /// waiting for the map screen — an affirmative choice here means the
  /// machine's location is visible the first time the user opens it.
  /// Skips while consent is still resolving or already recorded.
  void _maybePromptMapConsent() {
    if (_mapConsentPrompted || !mounted) return;
    if (ref.read(currentUserProvider) == null) return;
    if (ref.read(mapConsentProvider).valueOrNull != MapConsent.undecided) {
      return;
    }
    _mapConsentPrompted = true;
    _showMapConsentPrompt();
  }

  Future<void> _showMapConsentPrompt() async {
    final l10n = context.l10n;
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.privacy_tip_outlined),
        title: Text(l10n.mapConsentTitle, textAlign: TextAlign.center),
        content: Text(l10n.mapConsentMessage, textAlign: TextAlign.center),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.mapConsentNotNow),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.mapConsentAllow),
          ),
        ],
      ),
    );
    if (!mounted || allow == null) return;
    if (allow) {
      await ref.read(mapConsentProvider.notifier).grant();
    } else {
      await ref.read(mapConsentProvider.notifier).decline();
    }
  }

  @override
  Widget build(BuildContext context) {
    // SIG 19: watch the notification socket provider so it stays alive
    // for the lifetime of the authenticated session.
    ref.watch(notificationSocketProvider);

    // Consent may still be resolving when the shell first builds after
    // login — prompt once it settles on undecided.
    ref.listen(mapConsentProvider, (_, next) {
      if (next.valueOrNull == MapConsent.undecided) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _maybePromptMapConsent(),
        );
      }
    });

    // Optional update prompt and restart prompt — evaluate when a decision
    // arrives or prompt state changes. Conditions are checked inside.
    ref.listen(updateGateProvider, (previous, next) {
      // Non-gated launch failures (optional flexible/store paths) have no
      // inline surface — the dialog is already closed — so a snackbar is
      // the only feedback. The mandatory gate shows failure copy inline
      // and is excluded here.
      final wasFailed = previous?.launchFailed ?? false;
      if (!wasFailed &&
          next.launchFailed &&
          !next.isRequiredActive &&
          mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.updateFailedTitle)));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeShowReadyDialog();
        _maybeShowOptionalUpdate();
      });
    });

    // A prompt deferred because of an outstanding command becomes due the
    // moment the command lifecycle settles.
    ref.listen(commandProvider, (previous, next) {
      if ((previous?.pending ?? false) && !next.pending) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _maybeShowReadyDialog();
          _maybeShowOptionalUpdate();
        });
      }
    });

    return Scaffold(
      body: widget.child,
      bottomNavigationBar: AppBottomNavigation(
        selectedIndex: _currentIndex(context),
        onDestinationSelected: (i) => context.go(_AppShell._routes[i]),
      ),
    );
  }
}

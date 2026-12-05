import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/theme/profile_metrics.dart';
import 'package:yantrago/core/theme/profile_theme.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Splash page — shown on app start while checking existing auth session.
///
/// The GoRouter redirect handles navigation to /login or /app/machines
/// when auth state changes. This page just shows a loading indicator.
/// We use a small delay to ensure the auth check has time to run.
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    // Give the auth check a moment, then let the router redirect handle it
    Future.delayed(const Duration(milliseconds: 500), () {
      _checkAndNavigate();
    });
  }

  void _checkAndNavigate() {
    if (_navigated || !mounted) return;

    final state = ref.read(authStateProvider);

    if (state is Authenticated) {
      _navigated = true;
      context.go('/app/machines');
    } else if (state is Unauthenticated || state is AuthError) {
      _navigated = true;
      context.go('/login');
    }
    // If still loading, the refreshListenable in the router will
    // trigger a redirect when authState changes.
  }

  @override
  Widget build(BuildContext context) {
    // Listen for auth state changes to navigate when ready
    ref.listen<AuthState>(authStateProvider, (previous, next) {
      if (_navigated || !mounted) return;
      if (next is Authenticated) {
        _navigated = true;
        context.go('/app/machines');
      } else if (next is Unauthenticated || next is AuthError) {
        _navigated = true;
        context.go('/login');
      }
    });

    final ProfileTheme colors = ProfileTheme.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colors.splashBackgroundTop,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Pale mint wash deepening toward the field band.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  colors.splashBackgroundTop,
                  colors.splashBackgroundBottom,
                ],
              ),
            ),
          ),

          // Farm landscape anchored to the bottom edge — a separate
          // region, never a full-screen background.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AspectRatio(
              aspectRatio: ProfileDims.splashFieldAspect,
              child: Image.asset(
                'assets/images/splash_field_bottom.png',
                fit: BoxFit.cover,
                alignment: Alignment.bottomCenter,
                excludeFromSemantics: true,
              ),
            ),
          ),

          // Brand group sits in the upper-middle region; proportional
          // alignment keeps it off the field on short screens.
          SafeArea(
            child: Align(
              alignment: const Alignment(0, -0.3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // Decorative — the wordmark text below announces the
                  // brand; a label here would double-announce.
                  Image.asset(
                    'assets/images/splash_brand_mark.png',
                    height: ProfileDims.splashMarkHeight,
                    excludeFromSemantics: true,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'YantraGO', // always-en: brand name
                    style: ProfileText.splashWordmark(
                      text.displaySmall,
                    ).copyWith(color: colors.deepGreen),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.splashTagline,
                    textAlign: TextAlign.center,
                    style: ProfileText.splashTagline(
                      text.bodyMedium,
                    ).copyWith(color: colors.textSecondary),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: ProfileDims.splashLoader,
                    height: ProfileDims.splashLoader,
                    child: CircularProgressIndicator(
                      strokeWidth: 3.5,
                      color: colors.primaryGreen,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/features/auth/providers/password_reset_provider.dart';
import 'package:yantrago/features/auth/widgets/login_brand_header.dart';
import 'package:yantrago/l10n/l10n.dart';

String recoveryTime(int seconds) {
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${pad(seconds ~/ 60)}:${pad(seconds % 60)}';
}

class RecoveryCard extends StatelessWidget {
  const RecoveryCard({
    super.key,
    required this.title,
    required this.state,
    required this.children,
    required this.action,
    required this.onPressed,
    required this.footer,
  });

  final String title;
  final RecoveryState state;
  final List<Widget> children;
  final String action;
  final VoidCallback? onPressed;
  final List<Widget> footer;

  String _error(BuildContext context) {
    final l = context.l10n;
    if (state.retryWait > 0 && !state.restart) {
      return l.recoveryRetry(recoveryTime(state.retryWait));
    }
    return switch (state.error) {
      'OTP_INVALID' => l.recoveryWrong,
      'OTP_EXPIRED' => l.recoveryExpired,
      'OTP_LOCKED' => l.recoveryLocked,
      'RESET_TOKEN_INVALID' => l.recoverySessionExpired,
      'VALIDATION_FAILED' => l.recoveryCheckInput,
      'PASSWORD_NOT_ALLOWED' => l.recoveryPasswordReuse,
      'RESET_OUTCOME_UNKNOWN' => l.recoveryUnknown,
      'OTP_RATE_LIMITED' => l.recoveryLimited,
      'NETWORK' => l.errorConnectionError,
      _ => l.recoveryUnavailable,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = LoginTheme.of(context);
    return Scaffold(
      backgroundColor: colors.pageBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: LoginDims.screenPadding,
              vertical: 16,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LoginBrandHeader(),
                  const SizedBox(height: 14),
                  _card(context, colors),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, LoginTheme colors) {
    final base = Theme.of(context).textTheme.bodyMedium;
    return Container(
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(LoginDims.cardRadius),
        boxShadow: [
          BoxShadow(
            color: Theme.of(context).shadowColor.withValues(alpha: .08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(LoginDims.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: LoginText.cardHeading(
                base,
              ).copyWith(color: colors.textPrimary),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 44, height: 4, color: colors.primaryGreen),
          ),
          const SizedBox(height: 16),
          ...children,
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error(context),
                  style: TextStyle(color: colors.dangerRed),
                ),
              ),
            ),
          const SizedBox(height: 18),
          _button(context, colors),
          ...footer,
        ],
      ),
    );
  }

  Widget _button(BuildContext context, LoginTheme colors) => FilledButton(
    onPressed: state.busy || state.retryWait > 0 ? null : onPressed,
    style: FilledButton.styleFrom(
      backgroundColor: colors.primaryGreen,
      foregroundColor: Colors.white,
      minimumSize: const Size(0, LoginDims.buttonHeight),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LoginDims.buttonRadius),
      ),
      textStyle: LoginText.button(Theme.of(context).textTheme.bodyMedium),
    ),
    child: state.busy
        ? const SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          )
        : Text(action, textAlign: TextAlign.center),
  );
}

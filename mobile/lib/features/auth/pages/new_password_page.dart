import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/utils/validation_error_messages.dart';
import 'package:yantrago/core/utils/validators.dart';
import 'package:yantrago/features/auth/providers/password_reset_provider.dart';
import 'package:yantrago/features/auth/widgets/login_field_decoration.dart';
import 'package:yantrago/features/auth/widgets/recovery_card.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/l10n/l10n.dart';

/// New-password screen — the final recovery step.
///
/// Consumes the single-use reset token held by [passwordResetProvider].
/// Never signs the user in: success always ends at a manual Back to Login.
class NewPasswordPage extends ConsumerStatefulWidget {
  const NewPasswordPage({super.key});

  @override
  ConsumerState<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends ConsumerState<NewPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(passwordResetProvider.notifier).refreshTime(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    ref.read(passwordResetProvider.notifier).resetPassword(_password.text);
  }

  void _restart() {
    ref.read(passwordResetProvider.notifier).restart();
    context.go('/forgot-password');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = ref.watch(passwordResetProvider);
    final unknown = s.error == 'RESET_OUTCOME_UNKNOWN';
    // Terminal states must not leak back into the verify page: the OTP
    // challenge is already consumed, so popping would strand the user on a
    // dead form. Back is also blocked while a reset is in flight so the
    // outcome is always presented here.
    final terminal = s.success || unknown || s.busy;
    return PopScope(
      canPop: !terminal,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && (s.success || unknown)) {
          context.go('/login');
        }
      },
      child: _card(context, l, s, unknown),
    );
  }

  Widget _card(
    BuildContext context,
    AppLocalizations l,
    RecoveryState s,
    bool unknown,
  ) {
    return RecoveryCard(
      title: s.success ? l.recoverySuccess : l.recoveryNewTitle,
      state: s,
      action: s.success || unknown
          ? l.recoveryBack
          : s.restart
          ? l.recoveryRestart
          : l.recoveryReset,
      onPressed: s.success || unknown
          ? () => context.go('/login')
          : s.restart
          ? _restart
          : _submit,
      footer: const [],
      children: s.disabled
          ? []
          : s.success
          ? [
              Icon(
                Icons.check_circle_outline,
                color: LoginTheme.of(context).successGreen,
                size: 56,
              ),
              const SizedBox(height: 12),
              Text(l.recoverySuccessHelp, textAlign: TextAlign.center),
            ]
          : unknown
          ? [
              Icon(
                Icons.help_outline,
                color: LoginTheme.of(context).successGreen,
                size: 56,
              ),
            ]
          : s.restart
          ? []
          : [
              Text(l.recoveryNewHelp),
              const SizedBox(height: 16),
              _fields(s),
              const SizedBox(height: 10),
              Text(
                l.recoveryTokenExpires(recoveryTime(s.remaining)),
                textAlign: TextAlign.center,
              ),
            ],
    );
  }

  Widget _fields(RecoveryState state) {
    return Form(
      key: _form,
      child: Column(
        children: [
          _field(
            controller: _password,
            hint: context.l10n.recoveryNewPassword,
            obscure: _obscurePassword,
            onToggle: () =>
                setState(() => _obscurePassword = !_obscurePassword),
            state: state,
            validator: (v) {
              final code = Validators.recoveryPassword(v);
              return code == null
                  ? null
                  : validationErrorMessage(context.l10n, code);
            },
          ),
          const SizedBox(height: 14),
          _field(
            controller: _confirm,
            hint: context.l10n.recoveryConfirmPassword,
            obscure: _obscureConfirm,
            onToggle: () => setState(() => _obscureConfirm = !_obscureConfirm),
            state: state,
            validator: (v) {
              final code = Validators.passwordConfirmation(v, _password.text);
              return code == null
                  ? null
                  : validationErrorMessage(context.l10n, code);
            },
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required bool obscure,
    required VoidCallback onToggle,
    required RecoveryState state,
    required String? Function(String?) validator,
  }) {
    final colors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;
    return TextFormField(
      controller: controller,
      enabled: !state.busy,
      obscureText: obscure,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.newPassword],
      autocorrect: false,
      enableSuggestions: false,
      onFieldSubmitted: (_) => _submit(),
      style: LoginText.inputValue(base).copyWith(color: colors.textPrimary),
      decoration: loginFieldDecoration(
        colors: colors,
        base: base,
        hint: hint,
        iconAsset: 'assets/icons/login/lock.svg',
        suffix: IconButton(
          icon: TintedSvgIcon(
            obscure
                ? 'assets/icons/login/eye.svg'
                : 'assets/icons/login/eye_off.svg',
            size: LoginDims.inputIcon,
            color: colors.textSecondary,
          ),
          onPressed: onToggle,
        ),
      ).copyWith(errorMaxLines: 3),
      validator: validator,
    );
  }
}

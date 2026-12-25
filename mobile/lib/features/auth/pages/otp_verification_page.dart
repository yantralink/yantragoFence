import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/utils/validation_error_messages.dart';
import 'package:yantrago/core/utils/validators.dart';
import 'package:yantrago/features/auth/providers/password_reset_provider.dart';
import 'package:yantrago/features/auth/widgets/login_field_decoration.dart';
import 'package:yantrago/features/auth/widgets/recovery_card.dart';
import 'package:yantrago/l10n/l10n.dart';

class OtpVerificationPage extends ConsumerStatefulWidget {
  const OtpVerificationPage({super.key});

  @override
  ConsumerState<OtpVerificationPage> createState() =>
      _OtpVerificationPageState();
}

class _OtpVerificationPageState extends ConsumerState<OtpVerificationPage> {
  final _form = GlobalKey<FormState>();
  final _otp = TextEditingController();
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
    _otp.dispose();
    super.dispose();
  }

  void _verify() {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    ref.read(passwordResetProvider.notifier).verify(_otp.text);
  }

  void _change() {
    if (context.canPop()) {
      context.pop();
    } else {
      ref.read(passwordResetProvider.notifier).restart();
      context.go('/forgot-password');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = ref.watch(passwordResetProvider);
    ref.listen(passwordResetProvider, (prev, next) {
      if (prev?.revision != next.revision || next.verified || next.restart) {
        _form.currentState?.reset();
        _otp.clear();
      }
    });
    return RecoveryCard(
      title: s.verified ? l.recoveryVerified : l.recoveryVerify,
      state: s,
      action: s.disabled
          ? l.recoveryBack
          : s.verified
          ? l.recoveryProceed
          : s.restart
          ? l.recoveryRestart
          : l.recoveryProceed,
      onPressed: s.disabled
          ? () => context.go('/login')
          : s.verified
          ? () => context.push('/forgot-password/reset')
          : s.restart
          ? _change
          : _verify,
      footer: s.verified || s.restart || s.disabled ? [] : _actions(s),
      children: s.disabled
          ? []
          : s.verified
          ? [
              Icon(
                Icons.verified_outlined,
                color: LoginTheme.of(context).successGreen,
                size: 56,
              ),
            ]
          : s.restart
          ? []
          : [
              Text(l.recoveryCodeHelp(s.maskedPhone ?? '')),
              const SizedBox(height: 16),
              _field(s),
              const SizedBox(height: 10),
              Text(
                l.recoveryExpires(recoveryTime(s.remaining)),
                textAlign: TextAlign.center,
              ),
            ],
    );
  }

  List<Widget> _actions(RecoveryState state) {
    final l = context.l10n;
    return [
      TextButton(
        onPressed: state.busy || state.resendWait > 0 || state.retryWait > 0
            ? null
            : ref.read(passwordResetProvider.notifier).resend,
        child: Text(
          state.resendWait > 0
              ? l.recoveryResendIn(recoveryTime(state.resendWait))
              : l.recoveryResend,
        ),
      ),
      TextButton(onPressed: _change, child: Text(l.recoveryChange)),
    ];
  }

  Widget _field(RecoveryState state) {
    final colors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;
    return Form(
      key: _form,
      child: TextFormField(
        controller: _otp,
        enabled: !state.busy,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.oneTimeCode],
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        style: LoginText.inputLabel(
          base,
        ).copyWith(color: colors.textPrimary, letterSpacing: 4),
        decoration: loginFieldDecoration(
          colors: colors,
          base: base,
          hint: context.l10n.recoveryCode,
          iconAsset: 'assets/icons/login/lock.svg',
        ).copyWith(errorMaxLines: 3),
        validator: (v) {
          final code = Validators.recoveryOtp(v ?? '');
          return code == null
              ? null
              : validationErrorMessage(context.l10n, code);
        },
        onFieldSubmitted: (_) => _verify(),
      ),
    );
  }
}

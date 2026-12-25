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

class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  final _phone = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final notifier = ref.read(passwordResetProvider.notifier);
    if (!_form.currentState!.validate() ||
        ref.read(passwordResetProvider).busy) {
      return;
    }
    FocusScope.of(context).unfocus();
    await notifier.send(_phone.text);
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        ref.read(passwordResetProvider).step != RecoveryStep.sent) {
      return;
    }
    await context.push('/forgot-password/verify');
    if (mounted && notifier.mounted) notifier.restart();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = ref.watch(passwordResetProvider);
    return RecoveryCard(
      title: l.recoveryTitle,
      state: state.maskedPhone == null ? state : const RecoveryState(),
      action: state.disabled ? l.recoveryBack : l.recoverySend,
      onPressed: state.disabled ? () => context.go('/login') : _send,
      footer: [
        TextButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/login'),
          child: Text(l.recoveryBack),
        ),
      ],
      children: [
        Text(l.recoveryHelp),
        const SizedBox(height: 18),
        _field(state),
      ],
    );
  }

  Widget _field(RecoveryState state) {
    final colors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;
    return Form(
      key: _form,
      child: TextFormField(
        controller: _phone,
        enabled: !state.busy,
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          TextInputFormatter.withFunction((old, value) {
            final digits = value.text;
            if (digits.length == 12 && digits.startsWith('91')) {
              return TextEditingValue(
                text: digits.substring(2),
                selection: const TextSelection.collapsed(offset: 10),
              );
            }
            return digits.length > 10 ? old : value;
          }),
        ],
        style: LoginText.inputValue(base).copyWith(color: colors.textPrimary),
        decoration: loginFieldDecoration(
          colors: colors,
          base: base,
          hint: context.l10n.recoveryPhone,
          prefix: Text(
            '+91',
            style: LoginText.inputLabel(base).copyWith(color: colors.deepGreen),
          ),
        ).copyWith(errorMaxLines: 3),
        validator: (v) {
          final code = Validators.recoveryMobile(v ?? '');
          return code == null
              ? null
              : validationErrorMessage(context.l10n, code);
        },
        onFieldSubmitted: (_) => _send(),
      ),
    );
  }
}

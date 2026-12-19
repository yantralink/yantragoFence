import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/network/network_error_messages.dart';
import 'package:yantrago/core/utils/validation_error_messages.dart';
import 'package:yantrago/core/utils/validators.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Mandatory first-login password screen.
///
/// The router keeps a marked user on this page until the backend accepts
/// the new password. The only way out without changing it is logout.
class SetPasswordPage extends ConsumerStatefulWidget {
  const SetPasswordPage({super.key});

  static const double maxContentWidth = 420;
  static const double sectionSpacing = 18;
  static const double fieldSpacing = 14;
  static const double compactSpacing = 8;
  static const double headerIconSize = 56;
  static const double submitProgressSize = 20;
  static const double logoutProgressSize = 18;
  static const double progressStrokeWidth = 2;
  static const int maxPasswordLength = 72;

  @override
  ConsumerState<SetPasswordPage> createState() => _SetPasswordPageState();
}

class _SetPasswordPageState extends ConsumerState<SetPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _obscureNewPassword = true;
  bool _obscureConfirmPassword = true;
  bool _isSubmitting = false;
  bool _isLoggingOut = false;

  bool get _isBusy => _isSubmitting || _isLoggingOut;

  @override
  void dispose() {
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);
    final error = await ref
        .read(authStateProvider.notifier)
        .setPassword(
          newPassword: _newPasswordController.text,
          confirmPassword: _confirmPasswordController.text,
        );
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (error != null) _showError(networkErrorMessage(context.l10n, error));
  }

  Future<void> _handleLogout() async {
    setState(() => _isLoggingOut = true);
    await ref.read(authStateProvider.notifier).logout();
    if (mounted) setState(() => _isLoggingOut = false);
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.setPasswordTitle),
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(child: Center(child: _buildScrollableForm(context))),
      ),
    );
  }

  Widget _buildScrollableForm(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(SetPasswordPage.sectionSpacing),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: SetPasswordPage.maxContentWidth,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              const SizedBox(height: SetPasswordPage.sectionSpacing),
              _buildPasswordFields(context),
              const SizedBox(height: SetPasswordPage.sectionSpacing),
              _buildActions(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Icon(
          Icons.lock_reset_outlined,
          size: SetPasswordPage.headerIconSize,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: SetPasswordPage.fieldSpacing),
        Text(
          l10n.setPasswordTitle,
          textAlign: TextAlign.center,
          style: textTheme.headlineSmall,
        ),
        const SizedBox(height: SetPasswordPage.compactSpacing),
        Text(
          l10n.setPasswordMessage,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium,
        ),
      ],
    );
  }

  Widget _buildPasswordFields(BuildContext context) {
    return Column(
      children: [
        _buildNewPasswordField(context),
        const SizedBox(height: SetPasswordPage.fieldSpacing),
        _buildConfirmPasswordField(context),
      ],
    );
  }

  Widget _buildNewPasswordField(BuildContext context) {
    return TextFormField(
      controller: _newPasswordController,
      obscureText: _obscureNewPassword,
      textInputAction: TextInputAction.next,
      autofillHints: const [AutofillHints.newPassword],
      decoration: _passwordDecoration(
        label: context.l10n.setPasswordNewLabel,
        obscure: _obscureNewPassword,
        onToggle: () =>
            setState(() => _obscureNewPassword = !_obscureNewPassword),
      ),
      validator: (value) => _validationMessage(
        context,
        Validators.password(
          value,
          maxLength: SetPasswordPage.maxPasswordLength,
        ),
      ),
    );
  }

  Widget _buildConfirmPasswordField(BuildContext context) {
    return TextFormField(
      controller: _confirmPasswordController,
      obscureText: _obscureConfirmPassword,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.newPassword],
      onFieldSubmitted: (_) => _isBusy ? null : _handleSubmit(),
      decoration: _passwordDecoration(
        label: context.l10n.setPasswordConfirmLabel,
        obscure: _obscureConfirmPassword,
        onToggle: () =>
            setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
      ),
      validator: (value) => _validationMessage(
        context,
        Validators.passwordConfirmation(value, _newPasswordController.text),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubmitButton(context),
        const SizedBox(height: SetPasswordPage.compactSpacing),
        _buildLogoutButton(context),
      ],
    );
  }

  Widget _buildSubmitButton(BuildContext context) {
    return FilledButton(
      onPressed: _isBusy ? null : _handleSubmit,
      child: _isSubmitting
          ? SizedBox(
              width: SetPasswordPage.submitProgressSize,
              height: SetPasswordPage.submitProgressSize,
              child: CircularProgressIndicator(
                strokeWidth: SetPasswordPage.progressStrokeWidth,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
            )
          : Text(context.l10n.setPasswordSubmit),
    );
  }

  Widget _buildLogoutButton(BuildContext context) {
    return TextButton.icon(
      onPressed: _isBusy ? null : _handleLogout,
      icon: _isLoggingOut
          ? const SizedBox(
              width: SetPasswordPage.logoutProgressSize,
              height: SetPasswordPage.logoutProgressSize,
              child: CircularProgressIndicator(
                strokeWidth: SetPasswordPage.progressStrokeWidth,
              ),
            )
          : const Icon(Icons.logout),
      label: Text(context.l10n.setPasswordLogout),
    );
  }

  InputDecoration _passwordDecoration({
    required String label,
    required bool obscure,
    required VoidCallback onToggle,
  }) {
    return InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      suffixIcon: IconButton(
        icon: Icon(obscure ? Icons.visibility : Icons.visibility_off),
        onPressed: onToggle,
      ),
    );
  }

  String? _validationMessage(BuildContext context, ValidationErrorCode? code) {
    return code == null ? null : validationErrorMessage(context.l10n, code);
  }
}

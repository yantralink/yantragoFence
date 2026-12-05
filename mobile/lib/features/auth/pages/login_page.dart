import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/network/network_error_messages.dart';
import 'package:yantrago/core/theme/login_metrics.dart';
import 'package:yantrago/core/theme/login_theme.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';
import 'package:yantrago/core/utils/validation_error_messages.dart';
import 'package:yantrago/core/utils/validators.dart';
import 'package:yantrago/core/widgets/app_page_body.dart';
import 'package:yantrago/core/widgets/language_picker_row.dart';
import 'package:yantrago/core/widgets/privacy_policy_link.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/auth/widgets/login_brand_header.dart';
import 'package:yantrago/l10n/l10n.dart';

/// Login page — full implementation with form validation and auth flow.
///
/// Accepts either email or phone number as the login identifier.
/// Customers log in with their phone number; admins log in with email.
///
/// Per AGENTS.md rule 9: sensitive operations require authorization.
/// Per AGENTS.md rule 12: production features require validation, error handling, logging.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoading = false;

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    await ref
        .read(authStateProvider.notifier)
        .login(
          email: _identifierController.text.trim(),
          password: _passwordController.text,
        );

    if (!mounted) return;
    setState(() => _isLoading = false);

    final l10n = context.l10n;
    final state = ref.read(authStateProvider);
    if (state is AuthError) {
      _showErrorSnackBar(networkErrorMessage(l10n, state.code));
    } else if (state is Authenticated) {
      context.go('/app/machines');
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Listen to auth state changes for error handling
    ref.listen<AuthState>(authStateProvider, (previous, next) {
      if (next is AuthError && mounted) {
        _showErrorSnackBar(networkErrorMessage(l10n, next.code));
      }
    });

    final ColorScheme colors = Theme.of(context).colorScheme;

    // Map a validation code to its localized message inside the widget
    // layer — validators themselves stay context-free.
    String? validate(String? value, ValidationErrorCode? code) =>
        code == null ? null : validationErrorMessage(l10n, code);

    final loginColors = LoginTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium;

    return Scaffold(
      backgroundColor: loginColors.pageBackground,
      body: AppPageBody(
        safeArea: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final form = Form(
              key: _formKey,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Artwork + brand + trust strip (Phase 3).
                  const LoginBrandHeader(),
                  const SizedBox(height: 14),

                  // White login card — heading, fields, action, helper,
                  // language chips and privacy link (Phases 4–6).
                  Container(
                    padding: const EdgeInsets.all(LoginDims.cardPadding),
                    decoration: BoxDecoration(
                      color: loginColors.cardSurface,
                      borderRadius: BorderRadius.circular(LoginDims.cardRadius),
                      boxShadow: [
                        BoxShadow(
                          color: colors.shadow.withValues(alpha: 0.08),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        // Card heading + short green accent bar.
                        Text(
                          l10n.loginCardHeading,
                          style: LoginText.cardHeading(
                            base,
                          ).copyWith(color: loginColors.textPrimary),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 44,
                          height: 4,
                          decoration: BoxDecoration(
                            color: loginColors.primaryGreen,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Identifier label + field (email or phone).
                        Text(
                          l10n.loginIdentifierLabel,
                          style: LoginText.inputLabel(
                            base,
                          ).copyWith(color: loginColors.textPrimary),
                        ),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _identifierController,
                          keyboardType: TextInputType.text,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          style: LoginText.inputValue(
                            base,
                          ).copyWith(color: loginColors.textPrimary),
                          decoration: _fieldDecoration(
                            colors: loginColors,
                            base: base,
                            hint: l10n.loginIdentifierHint,
                            iconAsset: 'assets/icons/login/user.svg',
                          ),
                          validator: (v) => validate(v, Validators.required(v)),
                        ),
                        const SizedBox(height: 14),

                        // Password label + field.
                        Text(
                          l10n.loginPasswordLabel,
                          style: LoginText.inputLabel(
                            base,
                          ).copyWith(color: loginColors.textPrimary),
                        ),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _handleLogin(),
                          style: LoginText.inputValue(
                            base,
                          ).copyWith(color: loginColors.textPrimary),
                          decoration: _fieldDecoration(
                            colors: loginColors,
                            base: base,
                            hint: l10n.loginPasswordLabel,
                            iconAsset: 'assets/icons/login/lock.svg',
                            suffix: IconButton(
                              icon: TintedSvgIcon(
                                _obscurePassword
                                    ? 'assets/icons/login/eye.svg'
                                    : 'assets/icons/login/eye_off.svg',
                                size: LoginDims.inputIcon,
                                color: loginColors.textSecondary,
                              ),
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                            ),
                          ),
                          validator: (v) => validate(v, Validators.password(v)),
                        ),
                        const SizedBox(height: 18),

                        // Login button — green primary action with the
                        // decorative arrow. Handler, busy spinner and
                        // disabled logic unchanged.
                        SizedBox(
                          width: double.infinity,
                          height: LoginDims.buttonHeight,
                          child: FilledButton(
                            onPressed: _isLoading ? null : _handleLogin,
                            style: FilledButton.styleFrom(
                              backgroundColor: loginColors.primaryGreen,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: loginColors.primaryGreen
                                  .withValues(alpha: 0.4),
                              disabledForegroundColor: Colors.white.withValues(
                                alpha: 0.7,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  LoginDims.buttonRadius,
                                ),
                              ),
                            ),
                            child: _isLoading
                                ? Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          l10n.loginButton,
                                          overflow: TextOverflow.ellipsis,
                                          style: LoginText.button(
                                            base,
                                          ).copyWith(color: Colors.white),
                                        ),
                                      ),
                                    ],
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          l10n.loginButton,
                                          overflow: TextOverflow.ellipsis,
                                          style: LoginText.button(
                                            base,
                                          ).copyWith(color: Colors.white),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const TintedSvgIcon(
                                        'assets/icons/login/arrow_right.svg',
                                        size: LoginDims.buttonIcon,
                                        color: Colors.white,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Farmer/admin guidance panel — light green
                        // surface with the info icon (Phase 5).
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: loginColors.greenSurface,
                            borderRadius: BorderRadius.circular(
                              LoginDims.panelRadius,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: TintedSvgIcon(
                                  'assets/icons/login/info.svg',
                                  size: LoginDims.panelIcon,
                                  color: loginColors.primaryGreen,
                                ),
                              ),
                              const SizedBox(width: 12),
                              // Thin separator between icon and copy,
                              // per the reference.
                              Container(
                                width: 1,
                                height: 44,
                                margin: const EdgeInsets.only(top: 2),
                                color: loginColors.border,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final line in l10n.loginHint.split(
                                      '\n',
                                    ))
                                      _helperLine(base, loginColors, line),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Pre-login language picker — native names,
                        // immediate switch, device-persisted (Phase 6).
                        const Center(child: LanguagePickerRow()),
                        const SizedBox(height: 6),

                        // Play policy: privacy policy must be reachable
                        // before sign-in (Phase 6).
                        const Center(child: PrivacyPolicyLink()),
                      ],
                    ),
                  ),
                ],
              ),
            );

            // Keyboard open → keep the scrollable path so the focused
            // field stays reachable above the inset.
            if (MediaQuery.viewInsetsOf(context).bottom > 0) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: LoginDims.screenPadding,
                  vertical: 16,
                ),
                child: form,
              );
            }

            // Otherwise everything must fit in one viewport: scale the
            // whole column down uniformly on short screens rather than
            // scrolling or clipping. Width is capped so tablets don't
            // stretch the phone-sized layout.
            final contentWidth = math.min(
              constraints.maxWidth - 2 * LoginDims.screenPadding,
              480.0,
            );
            return Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: LoginDims.screenPadding,
                vertical: 16,
              ),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(width: contentWidth, child: form),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// One line of the farmer/admin guidance — the lead word before the
  /// colon renders bold deep-green, the rest in normal weight, matching
  /// the reference's "Farmers: …" / "Admins: …" treatment.
  Widget _helperLine(TextStyle? base, LoginTheme colors, String line) {
    final split = line.indexOf(':');
    if (split < 0) {
      return Text(
        line,
        style: LoginText.helper(base).copyWith(color: colors.textPrimary),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${line.substring(0, split)}: ',
              style: LoginText.helper(
                base,
              ).copyWith(fontWeight: FontWeight.w700, color: colors.deepGreen),
            ),
            TextSpan(
              text: line.substring(split + 1).trim(),
              style: LoginText.helper(base).copyWith(color: colors.textPrimary),
            ),
          ],
        ),
      ),
    );
  }

  /// Field decoration per the Login UI spec: white fill, 14dp radius,
  /// 1dp #E2E8E5 outline, deep-green prefix icon. Visual only — the
  /// surrounding TextFormField keeps its controller and validator.
  InputDecoration _fieldDecoration({
    required LoginTheme colors,
    required TextStyle? base,
    required String hint,
    required String iconAsset,
    Widget? suffix,
  }) {
    OutlineInputBorder outline(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(LoginDims.inputRadius),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    return InputDecoration(
      hintText: hint,
      hintStyle: LoginText.inputValue(
        base,
      ).copyWith(color: colors.textSecondary),
      prefixIcon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 14),
          TintedSvgIcon(
            iconAsset,
            size: LoginDims.inputIcon,
            color: colors.deepGreen,
          ),
          const SizedBox(width: 12),
          // Thin separator between icon and text, per the reference.
          Container(width: 1, height: 24, color: colors.border),
          const SizedBox(width: 4),
        ],
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 56, minHeight: 24),
      suffixIcon: suffix,
      filled: true,
      fillColor: colors.cardSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
      border: outline(colors.border),
      enabledBorder: outline(colors.border),
      focusedBorder: outline(colors.primaryGreen, 1.5),
      errorBorder: outline(colors.dangerRed),
      focusedErrorBorder: outline(colors.dangerRed, 1.5),
    );
  }
}

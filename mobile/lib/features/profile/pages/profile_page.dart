import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:yantrago/core/config/app_config.dart';
import 'package:yantrago/core/services/account_service.dart';
import 'package:yantrago/core/theme/profile_metrics.dart';
import 'package:yantrago/core/theme/profile_theme.dart';
import 'package:yantrago/core/utils/link_launcher.dart';
import 'package:yantrago/core/widgets/app_page_body.dart';
import 'package:yantrago/core/widgets/app_state_panel.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/profile/providers/profile_provider.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/user.dart';

/// Profile page — identity header plus a settings menu.
///
/// Each setting opens its own screen (drill-down via context.push):
/// Account Details, Notification, Language Settings, Theft Protection
/// Settings, and Command History.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  @override
  Widget build(BuildContext context) {
    final user = ref.watch(profileProvider);
    final l10n = context.l10n;
    final colors = ProfileTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // No AppBar on this screen — the farm-field band carries the title,
    // so set status-bar icon contrast here.
    final overlayStyle = isDark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;

    if (user == null) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: Scaffold(
          backgroundColor: colors.pageBackground,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: <Widget>[
                const _ProfileHeaderBand(),
                Expanded(
                  child: AppStatePanel.empty(
                    title: l10n.notSignedIn,
                    message: l10n.pleaseLogIn,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final TextTheme text = Theme.of(context).textTheme;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor: colors.pageBackground,
        body: SafeArea(
          bottom: false,
          child: AppPageBody(
            scrollable: true,
            safeArea: false,
            padding: const EdgeInsets.only(bottom: 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const _ProfileHeaderBand(),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ProfileDims.screenPadding,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _IdentityCard(user: user, text: text),
                      const SizedBox(height: 16),

                      // Settings menu
                      _SectionLabel(title: l10n.settingsSection),
                      _ProfileCard(
                        child: Column(
                          children: <Widget>[
                            _SettingsTile(
                              iconAsset: 'assets/icons/profile/user.svg',
                              label: l10n.accountDetails,
                              onTap: () => context.push('/app/profile/account'),
                            ),
                            _SettingsDivider(),
                            _SettingsTile(
                              iconAsset: 'assets/icons/profile/bell.svg',
                              label: l10n.notificationTitle,
                              onTap: () => context.push(
                                '/app/notifications/preferences',
                              ),
                            ),
                            _SettingsDivider(),
                            _SettingsTile(
                              iconAsset: 'assets/icons/profile/globe.svg',
                              label: l10n.languageSettings,
                              onTap: () =>
                                  context.push('/app/profile/language'),
                            ),
                            _SettingsDivider(),
                            _SettingsTile(
                              iconAsset: 'assets/icons/profile/shield.svg',
                              label: l10n.theftProtectionSettings,
                              onTap: () =>
                                  context.push('/app/profile/theft-protection'),
                            ),
                            _SettingsDivider(),
                            _SettingsTile(
                              iconAsset: 'assets/icons/profile/history.svg',
                              label: l10n.commandHistory,
                              onTap: () =>
                                  context.push('/app/profile/commands'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Support, privacy policy & deletion request — Play requires
                      // the policy and an erasure-request path to be discoverable
                      // from the app.
                      _SectionLabel(title: l10n.supportPrivacySection),
                      const _SupportPrivacyCard(),
                      const SizedBox(height: 24),

                      // Logout — full-width red action with the supplied
                      // icon; confirmation/session-clearing unchanged.
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: FilledButton(
                          onPressed: () =>
                              ref.read(authStateProvider.notifier).logout(),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.dangerRed,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              const TintedSvgIcon(
                                'assets/icons/profile/logout.svg',
                                size: 22,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                l10n.logOut,
                                style: ProfileText.logout(
                                  text.bodyLarge,
                                ).copyWith(color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // App version + build number
                      const _AppVersionLabel(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Top band — the existing farm_field_header artwork fades in from the
/// right behind the localized page title (Addendum A: shallow crop, pale
/// left fade keeps the title legible). Presentation only.
class _ProfileHeaderBand extends StatelessWidget {
  const _ProfileHeaderBand();

  static const double _artworkWidth = 0.72;

  @override
  Widget build(BuildContext context) {
    final colors = ProfileTheme.of(context);
    final background = colors.pageBackground;
    final clear = background.withValues(alpha: 0);
    return SizedBox(
      height: ProfileDims.headerBandHeight,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ExcludeSemantics(
            child: Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: _artworkWidth,
                heightFactor: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    Image.asset(
                      'assets/images/farm_field_header.png',
                      fit: BoxFit.cover,
                      alignment: Alignment.centerRight,
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [background, clear]),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            background,
                            clear,
                            clear,
                            background,
                            background,
                          ],
                          stops: const [0, 0.22, 0.55, 0.86, 1],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ProfileDims.screenPadding,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                header: true,
                child: Text(
                  context.l10n.profileTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ProfileText.pageTitle(
                    Theme.of(context).textTheme.headlineMedium,
                  ).copyWith(color: colors.primaryGreen),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// White rounded surface used by every card group on this screen —
/// cardSurface fill, 20dp radius, thin border (spec §5).
class _ProfileCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _ProfileCard({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    final colors = ProfileTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(ProfileDims.cardRadius),
        border: Border.all(color: colors.border),
      ),
      // Keep the rows' ink ripple inside the rounded corners.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(ProfileDims.cardRadius),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Muted sentence-case section label (spec §4: 14–16sp semi-bold).
class _SectionLabel extends StatelessWidget {
  final String title;

  const _SectionLabel({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 20, bottom: 8),
      child: Text(
        title,
        style: ProfileText.sectionLabel(
          Theme.of(context).textTheme.labelLarge,
        ).copyWith(color: ProfileTheme.of(context).mutedText),
      ),
    );
  }
}

/// Compact identity card — circular initial avatar beside the name and
/// account detail. Values and initial-letter logic unchanged.
class _IdentityCard extends StatelessWidget {
  final User user;
  final TextTheme text;

  const _IdentityCard({required this.user, required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = ProfileTheme.of(context);
    final String initials = user.fullName.isNotEmpty
        ? user.fullName[0].toUpperCase()
        : '?';
    return _ProfileCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Row(
        children: <Widget>[
          CircleAvatar(
            radius: ProfileDims.avatarRadius,
            backgroundColor: colors.softGreen,
            child: Text(
              initials,
              style: ProfileText.profileName(
                text.headlineSmall,
              ).copyWith(color: colors.deepGreen),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  user.fullName,
                  style: ProfileText.profileName(
                    text.titleLarge,
                  ).copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  user.email,
                  style: ProfileText.phone(
                    text.bodyMedium,
                  ).copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A tappable settings menu row: icon, label, chevron.
class _SettingsTile extends StatelessWidget {
  final String iconAsset;
  final String label;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.iconAsset,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = ProfileTheme.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: ProfileDims.rowMinHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            children: <Widget>[
              TintedSvgIcon(
                iconAsset,
                size: ProfileDims.rowIcon,
                color: colors.blueAccent,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: ProfileText.rowLabel(
                    text.bodyLarge,
                  ).copyWith(color: colors.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              TintedSvgIcon(
                'assets/icons/profile/chevron-right.svg',
                size: ProfileDims.chevron,
                color: colors.mutedText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Support & privacy rows: contact support, open the privacy policy, and
/// submit an account-deletion request to the backend.
class _SupportPrivacyCard extends ConsumerStatefulWidget {
  const _SupportPrivacyCard();

  @override
  ConsumerState<_SupportPrivacyCard> createState() =>
      _SupportPrivacyCardState();
}

class _SupportPrivacyCardState extends ConsumerState<_SupportPrivacyCard> {
  bool _deletionBusy = false;

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _contactSupport() async {
    if (!await launchEmail(AppConfig.supportEmail) && mounted) {
      _snack(context.l10n.couldNotOpenLink);
    }
  }

  Future<void> _openPrivacyPolicy() async {
    if (!await launchExternalUrl(AppConfig.privacyPolicyUrl) && mounted) {
      _snack(context.l10n.couldNotOpenLink);
    }
  }

  Future<void> _requestDeletion() async {
    if (_deletionBusy) return;
    setState(() => _deletionBusy = true);
    final ok = await ref.read(accountServiceProvider).requestAccountDeletion();
    if (!mounted) return;
    setState(() => _deletionBusy = false);
    final l10n = context.l10n;
    _snack(
      ok
          ? l10n.deletionRequestSent
          : l10n.deletionRequestFailed(AppConfig.privacyEmail),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return _ProfileCard(
      child: Column(
        children: <Widget>[
          _SettingsTile(
            iconAsset: 'assets/icons/profile/support.svg',
            label: '${l10n.contactSupport} — ${AppConfig.supportEmail}',
            onTap: _contactSupport,
          ),
          _SettingsDivider(),
          _SettingsTile(
            iconAsset: 'assets/icons/profile/privacy.svg',
            label: l10n.privacyPolicy,
            onTap: _openPrivacyPolicy,
          ),
          _SettingsDivider(),
          _SettingsTile(
            iconAsset: 'assets/icons/profile/trash.svg',
            label: l10n.requestAccountDeletion,
            onTap: _requestDeletion,
          ),
          // Explanatory note sits under the deletion row's label column.
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 0, 8, 8),
            child: Text(
              l10n.deletionPolicyNote,
              style: ProfileText.supporting(
                Theme.of(context).textTheme.bodySmall,
              ).copyWith(color: ProfileTheme.of(context).textSecondary),
            ),
          ),
          if (_deletionBusy)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
    );
  }
}

/// Thin separator between settings rows.
class _SettingsDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: ProfileTheme.of(context).border,
    );
  }
}

/// Small app version + build number shown under the logout button, e.g.
/// "v1.0.0 (59)". Build number matches the CI release tag because the APK
/// workflow passes --build-number=${{ github.run_number }}.
class _AppVersionLabel extends StatefulWidget {
  const _AppVersionLabel();

  @override
  State<_AppVersionLabel> createState() => _AppVersionLabelState();
}

class _AppVersionLabelState extends State<_AppVersionLabel> {
  String? _label;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _label = 'v${info.version} (${info.buildNumber})');
    } catch (_) {
      // Platform info unavailable (tests, unsupported platforms) — stay hidden.
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const SizedBox.shrink();
    return Text(
      label,
      textAlign: TextAlign.center,
      style: ProfileText.version(
        Theme.of(context).textTheme.bodySmall,
      ).copyWith(color: ProfileTheme.of(context).mutedText),
    );
  }
}

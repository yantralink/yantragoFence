import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:yantrago/core/theme/app_semantic_colors.dart';
import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/core/widgets/app_state_panel.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_header.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_summary_strip.dart';
import 'package:yantrago/features/machines/widgets/machine_card.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/user.dart';

/// Machine list page — shows all machines assigned to the current user.
///
/// Per AGENTS.md: organization_id comes from JWT, never from request body.
/// The provider handles tenant isolation; this page only renders results.
class MachineListPage extends ConsumerWidget {
  const MachineListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final machines = ref.watch(machineListProvider);
    final user = ref.watch(currentUserProvider);
    final l10n = context.l10n;
    final colors = MachineListTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // No AppBar on this screen, so set status-bar icon contrast here.
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: colors.pageBackground,
        body: SafeArea(
          bottom: false,
          child: Theme(
            data: _greenAccentTheme(context, colors),
            child: machines.when(
              loading: () => _withHeader(
                user,
                AppStatePanel.loading(message: l10n.loadingMachines),
              ),
              error: (_, __) => _withHeader(
                user,
                AppStatePanel.error(
                  message: l10n.machinesLoadFailed,
                  onRetry: () => ref.refresh(machineListProvider.future),
                ),
              ),
              data: (list) => list.isEmpty
                  ? _withHeader(
                      user,
                      AppStatePanel.empty(
                        title: l10n.machinesEmptyTitle,
                        message: l10n.machinesEmptyMessage,
                        icon: Icons.precision_manufacturing_outlined,
                        onRetry: () => ref.refresh(machineListProvider.future),
                      ),
                    )
                  : _MachineList(user: user, machines: list),
            ),
          ),
        ),
      ),
    );
  }

  /// The shared loading / error / empty panels take their accent from the
  /// global (blue) theme; on this screen they use the listing green.
  ThemeData _greenAccentTheme(BuildContext context, MachineListTheme colors) {
    final theme = Theme.of(context);
    final semantic = theme.extension<AppSemanticColors>();
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: colors.primaryGreen),
      progressIndicatorTheme: theme.progressIndicatorTheme.copyWith(
        color: colors.primaryGreen,
      ),
      extensions: [
        ...theme.extensions.values.where((e) => e is! AppSemanticColors),
        if (semantic != null)
          semantic.copyWith(
            primary: colors.primaryGreen,
            primarySoft: colors.softGreen,
            onActionBlue: colors.onPrimaryGreen,
          ),
      ],
    );
  }

  /// Keeps the brand header and greeting visible above non-list states.
  /// Scrolls when the panel does not fit (small screens, large text).
  Widget _withHeader(User? user, Widget panel) => CustomScrollView(
    slivers: [
      SliverToBoxAdapter(child: _ListHeader(user: user)),
      SliverFillRemaining(hasScrollBody: false, child: panel),
    ],
  );
}

/// Brand header and farmer greeting.
class _ListHeader extends StatelessWidget {
  final User? user;
  const _ListHeader({required this.user});

  @override
  Widget build(BuildContext context) {
    final fullName = user?.fullName.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            MachineListDims.pagePadding,
            MachineListDims.sectionGap,
            MachineListDims.pagePadding,
            0,
          ),
          child: MachineListBrandHeader(
            // always-en: organization display name / brand fallback
            title: user?.organizationName ?? 'YantraGO',
          ),
        ),
        FarmerGreeting(
          greeting: context.l10n.greetingNamaste,
          name: fullName.isEmpty ? null : fullName.split(RegExp(r'\s+')).first,
        ),
      ],
    );
  }
}

class _MachineList extends ConsumerWidget {
  final User? user;
  final List<Machine> machines;

  const _MachineList({required this.user, required this.machines});

  /// Header block + summary strip precede the machine cards.
  static const int _leadingItems = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      color: MachineListTheme.of(context).primaryGreen,
      onRefresh: () async {
        // Address providers depend on location, so both refresh together.
        ref.invalidate(machineLocationProvider);
        ref.invalidate(machineListProvider);
        await ref.read(machineListProvider.future);
      },
      // Build only nearby cards: adding addresses must not geocode the
      // entire fetched fleet when the first screenful is displayed.
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: MachineListDims.sectionGap * 2),
        itemCount: machines.length + _leadingItems,
        itemBuilder: (context, index) {
          if (index == 0) return _ListHeader(user: user);
          if (index == 1) return _summary(context);
          final machine = machines[index - _leadingItems];
          return Padding(
            key: ValueKey(machine.id),
            padding: const EdgeInsets.fromLTRB(
              MachineListDims.pagePadding,
              MachineListDims.sectionGap,
              MachineListDims.pagePadding,
              0,
            ),
            child: MachineCard(
              machine: machine,
              onTap: () => context.push('/app/machines/${machine.id}'),
              onLocation: () =>
                  context.push('/app/machines/${machine.id}/location'),
              onHistory: () => context.push('/app/profile/commands'),
              onControl: () => context.push('/app/machines/${machine.id}'),
            ),
          );
        },
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final l10n = context.l10n;
    int count(MachineOnOffStatus status) =>
        machines.where((m) => machineOnOffStatus(m) == status).length;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MachineListDims.pagePadding,
      ),
      child: MachineSummaryStrip(
        totalLabel: l10n.machinesTotalCount(machines.length),
        onLabel: l10n.machinesOnCount(count(MachineOnOffStatus.on)),
        offLabel: l10n.machinesOffCount(count(MachineOnOffStatus.off)),
      ),
    );
  }
}

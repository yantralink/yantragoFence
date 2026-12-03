// Tests for the Machine Details design system (Moraya Agrotech Machine
// Details v1): exact color tokens, status styling and the reusable
// Phase 2 components.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/detail_info_card.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_chip.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_style.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

import '../support/golden_fonts.dart';

/// Phase 2 gallery: the reusable components in all three states plus a
/// sample information card, composed the way the screen will use them.
class _DetailGallery extends StatelessWidget {
  final MachineOnOffStatus status;

  const _DetailGallery({required this.status});

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final style = DetailStatusStyle.of(context, status);
    final label = switch (status) {
      MachineOnOffStatus.on => 'Machine is ON',
      MachineOnOffStatus.off => 'Machine is OFF',
      MachineOnOffStatus.unknown => 'Status unavailable',
    };
    return ColoredBox(
      color: colors.pageBackground,
      child: Padding(
        padding: const EdgeInsets.all(MachineDetailDims.screenPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DetailStatusChip(
              label: switch (status) {
                MachineOnOffStatus.on => 'ON',
                MachineOnOffStatus.off => 'OFF',
                MachineOnOffStatus.unknown => '—',
              },
              foreground: style.strong,
              background: style.soft,
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(MachineDetailDims.cardPadding),
              decoration: BoxDecoration(
                color: style.soft,
                borderRadius: BorderRadius.circular(
                  MachineDetailDims.cardRadius,
                ),
              ),
              child: Row(
                children: [
                  MachineDetailIcon(
                    style.powerAsset,
                    size: MachineDetailDims.heroIcon,
                    color: style.strong,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: MachineDetailText.heroStatus(
                        Theme.of(context).textTheme.bodyLarge,
                      ).copyWith(color: style.headline),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            DetailInfoCard(
              iconAsset: MachineDetailAssets.zap,
              iconColor: colors.amberAccent,
              label: 'Voltage',
              value: '12.4 V',
              valueColor: colors.textPrimary,
              detail: 'Latest sample',
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _pump(
  WidgetTester tester, {
  MachineOnOffStatus status = MachineOnOffStatus.on,
  bool dark = false,
}) async {
  tester.view.physicalSize = const Size(1080, 1600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await loadRobotoForGoldens();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: Scaffold(
        body: Center(child: _DetailGallery(status: status)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('MachineDetailTheme', () {
    test('light tokens match the exact specification hexes', () {
      const t = MachineDetailTheme.light;
      expect(t.pageBackground, const Color(0xFFF7FAF7));
      expect(t.cardSurface, const Color(0xFFFFFFFF));
      expect(t.primaryGreen, const Color(0xFF087A35));
      expect(t.deepGreen, const Color(0xFF075C2B));
      expect(t.statusOn, const Color(0xFF16A34A));
      expect(t.statusOnSoft, const Color(0xFFE8F6EC));
      expect(t.statusOff, const Color(0xFFE52424));
      expect(t.dangerDeep, const Color(0xFFB91C1C));
      expect(t.statusOffSoft, const Color(0xFFFDE9E8));
      expect(t.textPrimary, const Color(0xFF17212F));
      expect(t.textSecondary, const Color(0xFF667085));
      expect(t.textMuted, const Color(0xFF98A2B3));
      expect(t.border, const Color(0xFFE2E8E5));
      expect(t.blueAction, const Color(0xFF2563EB));
      expect(t.blueSoft, const Color(0xFFEFF6FF));
      expect(t.tealAccent, const Color(0xFF0F9D91));
      expect(t.amberAccent, const Color(0xFFF59E0B));
      expect(t.statusNeutral, const Color(0xFF64748B));
    });

    test('is registered on both app themes', () {
      expect(
        AppTheme.lightTheme.extension<MachineDetailTheme>(),
        MachineDetailTheme.light,
      );
      expect(
        AppTheme.darkTheme.extension<MachineDetailTheme>(),
        MachineDetailTheme.dark,
      );
    });
  });

  group('DetailStatusStyle', () {
    const t = MachineDetailTheme.light;

    test('ON is green with the power icon', () {
      final s = DetailStatusStyle.resolve(t, MachineOnOffStatus.on);
      expect(s.strong, const Color(0xFF16A34A));
      expect(s.soft, const Color(0xFFE8F6EC));
      expect(s.powerAsset, MachineDetailAssets.power);
    });

    test('OFF is red with the deep-red headline and power-off icon', () {
      final s = DetailStatusStyle.resolve(t, MachineOnOffStatus.off);
      expect(s.strong, const Color(0xFFE52424));
      expect(s.soft, const Color(0xFFFDE9E8));
      expect(s.headline, const Color(0xFFB91C1C));
      expect(s.powerAsset, MachineDetailAssets.powerOff);
    });

    test('unknown is neutral grey, never ON or OFF colors', () {
      final s = DetailStatusStyle.resolve(t, MachineOnOffStatus.unknown);
      expect(s.strong, const Color(0xFF64748B));
      expect(s.strong, isNot(const Color(0xFF16A34A)));
      expect(s.strong, isNot(const Color(0xFFE52424)));
    });
  });

  group('BOLD icon assets', () {
    for (final asset in [
      MachineDetailAssets.power,
      MachineDetailAssets.powerOff,
      MachineDetailAssets.shieldCheck,
      MachineDetailAssets.shieldAlert,
      MachineDetailAssets.batteryFull,
      MachineDetailAssets.batteryLow,
      MachineDetailAssets.plugZap,
      MachineDetailAssets.signal,
      MachineDetailAssets.zap,
      MachineDetailAssets.clock,
      MachineDetailAssets.pencil,
      MachineDetailAssets.mapPin,
      MachineDetailAssets.arrowLeft,
    ]) {
      testWidgets('$asset renders as a tinted SVG', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            home: MachineDetailIcon(asset, color: Colors.red),
          ),
        );
        expect(find.byType(MachineDetailIcon), findsOneWidget);
      });
    }
  });

  group('detail components', () {
    testWidgets('chip, hero shell and info card follow the same status', (
      tester,
    ) async {
      const t = MachineDetailTheme.light;
      await _pump(tester, status: MachineOnOffStatus.on);
      expect(find.text('Machine is ON'), findsOneWidget);
      expect(find.text('ON'), findsOneWidget);
      expect(find.text('Voltage'), findsOneWidget);
      expect(find.text('12.4 V'), findsOneWidget);

      await _pump(tester, status: MachineOnOffStatus.off);
      expect(find.text('Machine is OFF'), findsOneWidget);

      await _pump(tester, status: MachineOnOffStatus.unknown);
      expect(find.text('Status unavailable'), findsOneWidget);
      // The hero never uses the ON or OFF surfaces in the unknown state.
      final hero = tester.widget<Container>(
        find
            .ancestor(
              of: find.text('Status unavailable'),
              matching: find.byType(Container),
            )
            .first,
      );
      final decoration = hero.decoration as BoxDecoration?;
      expect(decoration?.color, isNot(t.statusOnSoft));
      expect(decoration?.color, isNot(t.statusOffSoft));
    });

    testWidgets('info card value carries the passed state color', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: DetailInfoCard(
              iconAsset: MachineDetailAssets.shieldAlert,
              iconColor: Color(0xFFE52424),
              label: 'Fence fault',
              value: 'Fault detected',
              valueColor: Color(0xFFE52424),
            ),
          ),
        ),
      );
      final value = tester.widget<Text>(find.text('Fault detected'));
      expect(value.style?.color, const Color(0xFFE52424));
    });

    testWidgets('golden: detail components in all three states', (
      tester,
    ) async {
      await _pump(tester, status: MachineOnOffStatus.on);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/machine_detail_components_on.png'),
      );
      await _pump(tester, status: MachineOnOffStatus.off);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/machine_detail_components_off.png'),
      );
      await _pump(tester, status: MachineOnOffStatus.unknown);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/machine_detail_components_unknown.png'),
      );
    }, tags: 'golden');
  });
}

// Tests for the Machine Listing design system (Moraya Agrotech v4):
// status mapping, status styling tokens, and the reusable widgets.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/machines/pages/machine_list_page.dart';
import 'package:yantrago/features/machines/providers/machine_address_provider.dart';
import 'package:yantrago/features/machines/providers/machine_location_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/models/user.dart';
import 'package:yantrago/core/theme/machine_list_metrics.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/fence_status_strip.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_card_actions.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_header.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_metadata_row.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/telemetry.dart';

import '../support/golden_fonts.dart';

Machine _machine(
  bool? ignitionOn, {
  bool online = true,
  String? fencingState,
  DateTime? ignitionUpdatedAt,
}) => Machine(
  id: 'm1',
  machineId: 'YG000009',
  name: 'North Field Fence',
  status: 'ACTIVE',
  isOnline: online,
  ignitionOn: ignitionOn,
  ignitionUpdatedAt: ignitionOn == null
      ? null
      : ignitionUpdatedAt ?? DateTime.now(),
  fencingState: fencingState,
  createdAt: DateTime(2026),
);

const _statusText = {
  MachineOnOffStatus.on: ('MACHINE ON', 'Machine running', 'ON'),
  MachineOnOffStatus.off: ('MACHINE OFF', 'Machine stopped', 'OFF'),
  MachineOnOffStatus.unknown: ('UNKNOWN', 'State unknown', '—'),
};

/// Every Phase 2 widget composed the way the screen will use them.
class _Gallery extends StatelessWidget {
  final MachineOnOffStatus status;
  final String name;
  final List<String> taps;

  const _Gallery({
    required this.status,
    required this.taps,
    this.name = 'North Field Fence',
  });

  @override
  Widget build(BuildContext context) {
    final colors = MachineListTheme.of(context);
    final (pill, detail, state) = _statusText[status]!;
    return ColoredBox(
      color: colors.pageBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: MachineListBrandHeader(title: 'Demo Farm'),
          ),
          const FarmerGreeting(greeting: 'Namaste,', name: 'Demo'),
          Padding(
            padding: const EdgeInsets.all(MachineListDims.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(name, style: MachineListText.machineName(colors)),
                Text('YG000009', style: MachineListText.machineId(colors)),
                const SizedBox(height: MachineListDims.sectionGap),
                Align(
                  alignment: Alignment.centerLeft,
                  child: MachineStatusPill(label: pill, status: status),
                ),
                const SizedBox(height: MachineListDims.sectionGap),
                FenceStatusStrip(
                  status: status,
                  title: 'Fence Status',
                  detail: detail,
                  stateLabel: state,
                ),
                const SizedBox(height: MachineListDims.sectionGap),
                const MachineMetadataRow(
                  left: MachineMetadataItem(
                    iconAsset: MachineListAssets.clock,
                    label: 'SIM Expire',
                    value: '08 Dec 2027',
                  ),
                  right: MachineMetadataItem(
                    iconAsset: MachineListAssets.locationPin,
                    label: 'Last known location',
                    value: 'Not available',
                  ),
                ),
                const SizedBox(height: MachineListDims.sectionGap),
                MachineDetailsButton(
                  label: 'View Machine Details',
                  onPressed: () => taps.add('details'),
                ),
                const SizedBox(height: MachineListDims.sectionGap),
                MachineQuickActions(
                  actions: [
                    MachineQuickAction(
                      iconAsset: MachineListAssets.locationPin,
                      label: 'Location',
                      onTap: () => taps.add('location'),
                    ),
                    MachineQuickAction(
                      iconAsset: MachineListAssets.history,
                      label: 'History',
                      onTap: () => taps.add('history'),
                    ),
                    MachineQuickAction(
                      iconAsset: MachineListAssets.control,
                      label: 'Control',
                      onTap: () => taps.add('control'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<List<String>> _pump(
  WidgetTester tester, {
  MachineOnOffStatus status = MachineOnOffStatus.off,
  bool dark = false,
  double width = 390,
  double scale = 1,
  String name = 'North Field Fence',
}) async {
  final taps = <String>[];
  await tester.binding.setSurfaceSize(Size(width, 2600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: RepaintBoundary(
            key: const ValueKey('listing-preview'),
            child: _Gallery(status: status, taps: taps, name: name),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return taps;
}

Finder _decorated(Color color) => find.byWidgetPredicate(
  (w) =>
      w is Container &&
      w.decoration is BoxDecoration &&
      (w.decoration! as BoxDecoration).color == color,
);

void main() {
  group('machineOnOffStatus', () {
    test('only the reported ACC/ignition state decides ON/OFF', () {
      expect(machineOnOffStatus(_machine(true)), MachineOnOffStatus.on);
      expect(machineOnOffStatus(_machine(false)), MachineOnOffStatus.off);
      expect(
        machineOnOffStatus(_machine(true, online: false)),
        MachineOnOffStatus.on,
      );
    });

    test('missing ACC never guesses ON/OFF', () {
      expect(machineOnOffStatus(_machine(null)), MachineOnOffStatus.unknown);
    });

    test('the relay/fencing state no longer affects the result', () {
      expect(
        machineOnOffStatus(_machine(true, fencingState: 'OFF')),
        MachineOnOffStatus.on,
      );
      expect(
        machineOnOffStatus(_machine(false, fencingState: 'ON')),
        MachineOnOffStatus.off,
      );
      expect(
        machineOnOffStatus(_machine(null, fencingState: 'ON')),
        MachineOnOffStatus.unknown,
      );
    });

    test('a live ACC override takes precedence over the REST snapshot', () {
      expect(
        machineOnOffStatus(_machine(false), liveIgnitionOn: true),
        MachineOnOffStatus.on,
      );
      expect(
        machineOnOffStatus(_machine(true), liveIgnitionOn: false),
        MachineOnOffStatus.off,
      );
    });

    test('fresh ACC inside the freshness window decides ON/OFF', () {
      final boundary = DateTime.now().subtract(
        kAccFreshnessWindow - const Duration(minutes: 1),
      );
      expect(
        machineOnOffStatus(_machine(true, ignitionUpdatedAt: boundary)),
        MachineOnOffStatus.on,
      );
      expect(
        machineOnOffStatus(_machine(false, ignitionUpdatedAt: boundary)),
        MachineOnOffStatus.off,
      );
    });

    test('stale ACC older than the freshness window is unknown', () {
      final stale = DateTime.now().subtract(
        kAccFreshnessWindow + const Duration(minutes: 1),
      );
      expect(
        machineOnOffStatus(_machine(true, ignitionUpdatedAt: stale)),
        MachineOnOffStatus.unknown,
      );
      expect(
        machineOnOffStatus(_machine(false, ignitionUpdatedAt: stale)),
        MachineOnOffStatus.unknown,
      );
    });

    test('ACC without a timestamp is unknown', () {
      final machine = Machine(
        id: 'm1',
        machineId: 'YG000009',
        name: 'North Field Fence',
        status: 'ACTIVE',
        isOnline: true,
        ignitionOn: true,
        createdAt: DateTime(2026),
      );
      expect(machineOnOffStatus(machine), MachineOnOffStatus.unknown);
    });

    test('a live ACC override still wins over a stale REST value', () {
      final stale = DateTime.now().subtract(
        kAccFreshnessWindow + const Duration(minutes: 1),
      );
      expect(
        machineOnOffStatus(
          _machine(false, ignitionUpdatedAt: stale),
          liveIgnitionOn: true,
        ),
        MachineOnOffStatus.on,
      );
    });
  });

  group('MachineStatusStyle', () {
    const light = MachineListTheme.light;

    test('ON is green with the fence_on shield', () {
      final style = MachineStatusStyle.resolve(light, MachineOnOffStatus.on);
      expect(style.strong, const Color(0xFF087A35));
      expect(style.soft, const Color(0xFFE5F5E5));
      expect(style.onStrong, const Color(0xFFFFFFFF));
      expect(style.shieldAsset, MachineListAssets.fenceOn);
    });

    test('OFF is red with the fence_off shield', () {
      final style = MachineStatusStyle.resolve(light, MachineOnOffStatus.off);
      expect(style.strong, const Color(0xFFE52424));
      expect(style.soft, const Color(0xFFFDE9E8));
      expect(style.shieldAsset, MachineListAssets.fenceOff);
    });

    test('unknown is neutral grey', () {
      final style = MachineStatusStyle.resolve(
        light,
        MachineOnOffStatus.unknown,
      );
      expect(style.strong, const Color(0xFF5F6E64));
      expect(style.soft, const Color(0xFFF0F2F0));
    });
  });

  group('MachineListTheme', () {
    test('light tokens match the v4 specification', () {
      const t = MachineListTheme.light;
      expect(t.primaryGreen, const Color(0xFF087A35));
      expect(t.deepGreen, const Color(0xFF075C2B));
      expect(t.darkText, const Color(0xFF17221B));
      expect(t.bodyText, const Color(0xFF4F5B53));
      expect(t.pageBackground, const Color(0xFFFBFAF5));
      expect(t.cardSurface, const Color(0xFFFFFFFF));
      expect(t.softGreen, const Color(0xFFEAF5E4));
      expect(t.softGreenBorder, const Color(0xFFDCEBDD));
      expect(t.divider, const Color(0xFFE5E9E5));
    });

    test('small text colors meet WCAG AA contrast on their surfaces', () {
      // The v4 greys (#7A857D) and the pill red on the soft strip failed
      // the 4.5:1 AA threshold, so the theme deliberately uses darkened
      // shades for text. Fill colors keep the exact specification hexes.
      const t = MachineListTheme.light;
      expect(t.mutedText, const Color(0xFF5F6E64));
      expect(t.statusUnknown, const Color(0xFF5F6E64));
      expect(t.statusOffText, const Color(0xFFC81D1D));
      // Pill and dot fills stay exactly as specified.
      expect(t.statusOff, const Color(0xFFE52424));
      expect(t.statusOn, const Color(0xFF087A35));
    });

    test('is registered on both app themes', () {
      expect(
        AppTheme.lightTheme.extension<MachineListTheme>(),
        MachineListTheme.light,
      );
      expect(
        AppTheme.darkTheme.extension<MachineListTheme>(),
        MachineListTheme.dark,
      );
    });
  });

  group('listing widgets', () {
    testWidgets('pill and fence strip follow the same status', (tester) async {
      const t = MachineListTheme.light;
      await _pump(tester, status: MachineOnOffStatus.on);
      expect(find.text('MACHINE ON'), findsOneWidget);
      // Pill + strip dot share the strong color.
      expect(_decorated(t.statusOn), findsNWidgets(2));
      expect(_decorated(t.statusOnSoft), findsOneWidget);
      expect(_decorated(t.statusOffSoft), findsNothing);

      await _pump(tester, status: MachineOnOffStatus.off);
      expect(find.text('MACHINE OFF'), findsOneWidget);
      expect(_decorated(t.statusOff), findsNWidgets(2));
      expect(_decorated(t.statusOffSoft), findsOneWidget);
      expect(_decorated(t.statusOnSoft), findsNothing);

      await _pump(tester, status: MachineOnOffStatus.unknown);
      expect(_decorated(t.statusUnknown), findsNWidgets(2));
      expect(_decorated(t.statusUnknownSoft), findsOneWidget);
      expect(_decorated(t.statusOnSoft), findsNothing);
      expect(_decorated(t.statusOffSoft), findsNothing);
    });

    testWidgets('details button and quick actions report taps', (tester) async {
      final taps = await _pump(tester);
      await tester.tap(find.text('View Machine Details'));
      await tester.tap(find.text('Location'));
      await tester.tap(find.text('History'));
      await tester.tap(find.text('Control'));
      expect(taps, ['details', 'location', 'history', 'control']);
    });

    testWidgets('controls meet the minimum touch target', (tester) async {
      await _pump(tester);
      final button = tester.getSize(find.byType(MachineDetailsButton));
      expect(button.height, greaterThanOrEqualTo(52));
      final actions = tester.getSize(find.byType(MachineQuickActions));
      expect(actions.height, greaterThanOrEqualTo(48));
    });

    testWidgets('greeting omits the name line when the name is empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: FarmerGreeting(greeting: 'Namaste,', name: '  '),
          ),
        ),
      );
      expect(find.text('Namaste,'), findsOneWidget);
      expect(find.byType(Text), findsOneWidget);
    });

    for (final dark in [false, true]) {
      for (final status in MachineOnOffStatus.values) {
        testWidgets(
          'dark=$dark ${status.name}: 320px at 200% text does not overflow',
          (tester) async {
            await _pump(
              tester,
              status: status,
              dark: dark,
              width: 320,
              scale: 2,
              name: 'North Field Cooperative Society Machine With A Long Name',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  // Windows golden baselines follow the repository's existing convention.
  for (final (status, dark) in [
    (MachineOnOffStatus.on, false),
    (MachineOnOffStatus.off, false),
    (MachineOnOffStatus.unknown, false),
    (MachineOnOffStatus.off, true),
  ]) {
    testWidgets(
      'listing widgets golden ${status.name} dark=$dark',
      tags: ['golden'],
      (tester) async {
        await loadRobotoForGoldens();
        await _pump(tester, status: status, dark: dark);
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate()) {
            final image = element.widget as Image;
            await precacheImage(image.image, element);
          }
        });
        await tester.pumpAndSettle();
        await expectLater(
          find.byKey(const ValueKey('listing-preview')),
          matchesGoldenFile(
            '../components/goldens/machine_listing_widgets_'
            '${status.name}_${dark ? 'dark' : 'light'}.png',
          ),
        );
      },
    );
  }

  testWidgets('machine list page golden', tags: ['golden'], (tester) async {
    await loadRobotoForGoldens();
    await tester.binding.setSurfaceSize(const Size(390, 1290));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Machine machine(String id, String name, bool ignitionOn, int hoursAgo) =>
        Machine(
          id: id,
          machineId: 'YG00001$id',
          name: name,
          status: 'ACTIVE',
          isOnline: true,
          ignitionOn: ignitionOn,
          ignitionUpdatedAt: DateTime.now(),
          createdAt: DateTime(2026),
          lastSeenAt: DateTime.now().subtract(Duration(hours: hoursAgo)),
          simExpiryDate: DateTime(2027, 12, 8),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWith(
            (ref) => const User(
              id: 'u1',
              email: 'demo@example.invalid',
              fullName: 'Demo User',
              role: 'CUSTOMER',
              active: true,
              organizationName: 'Demo Farm',
            ),
          ),
          machineListProvider.overrideWith(
            (ref) async => [
              machine('1', 'North Field Fence', false, 5),
              machine('2', 'West Field Fence', true, 2),
            ],
          ),
          machineLocationProvider.overrideWith((ref, id) async => null),
          machineAddressProvider.overrideWith((ref, id) async => null),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: const RepaintBoundary(
            key: ValueKey('page-preview'),
            child: MachineListPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(const ValueKey('page-preview')),
      matchesGoldenFile('../components/goldens/machine_list_page_light.png'),
    );
  });
}

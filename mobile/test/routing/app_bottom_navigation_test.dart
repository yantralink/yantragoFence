// Tests for the app shell's bottom navigation bar.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/theme/machine_list_theme.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_list_assets.dart';
import 'package:yantrago/features/notifications/providers/notification_provider.dart';
import 'package:yantrago/l10n/generated/app_localizations.dart';
import 'package:yantrago/routing/app_bottom_navigation.dart';

import '../support/golden_fonts.dart';

Future<List<int>> _pump(
  WidgetTester tester, {
  int selected = 0,
  int unread = 0,
  bool dark = false,
  double width = 390,
  double scale = 1,
  Locale locale = const Locale('en'),
}) async {
  final taps = <int>[];
  await tester.binding.setSurfaceSize(Size(width, 400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [unreadCountProvider.overrideWith((ref) async => unread)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          bottomNavigationBar: RepaintBoundary(
            key: const ValueKey('nav-preview'),
            child: AppBottomNavigation(
              selectedIndex: selected,
              onDestinationSelected: taps.add,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return taps;
}

void main() {
  testWidgets('shows the four existing tabs in order', (tester) async {
    await _pump(tester);
    final labels = tester
        .widgetList<NavigationDestination>(find.byType(NavigationDestination))
        .map((d) => d.label)
        .toList();
    expect(labels, ['Machines', 'Notifications', 'Analytics', 'Profile']);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
  });

  testWidgets('reports the tapped destination index', (tester) async {
    final taps = await _pump(tester);
    await tester.tap(find.text('Notifications'));
    await tester.tap(find.text('Analytics'));
    await tester.tap(find.text('Profile'));
    await tester.tap(find.text('Machines'));
    expect(taps, [1, 2, 3, 0]);
  });

  testWidgets('selected tab is deep green, others muted', (tester) async {
    await _pump(tester, selected: 2);
    const colors = MachineListTheme.light;
    final icons = tester.widgetList<MachineListIcon>(
      find.byType(MachineListIcon),
    );
    expect(icons.where((i) => i.color == colors.deepGreen), hasLength(1));
    expect(icons.where((i) => i.color == colors.mutedText), hasLength(3));
    expect(find.byType(SvgPicture), findsNWidgets(4));
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('keeps the unread badge on the alerts tab', (tester) async {
    await _pump(tester, unread: 3);
    expect(find.byType(Badge), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('shows no badge when nothing is unread', (tester) async {
    await _pump(tester);
    expect(find.byType(Badge), findsNothing);
  });

  testWidgets('destinations meet the minimum touch target', (tester) async {
    await _pump(tester, width: 320);
    for (final element in find.byType(NavigationDestination).evaluate()) {
      final size = element.size!;
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  for (final lang in ['en', 'hi', 'mr']) {
    for (final dark in [false, true]) {
      testWidgets('$lang dark=$dark: 320px at 200% text does not overflow', (
        tester,
      ) async {
        await _pump(
          tester,
          dark: dark,
          width: 320,
          scale: 2,
          locale: Locale(lang),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('bottom navigation golden', tags: ['golden'], (tester) async {
    await loadRobotoForGoldens();
    await _pump(tester, unread: 3);
    await expectLater(
      find.byKey(const ValueKey('nav-preview')),
      matchesGoldenFile(
        '../components/goldens/app_bottom_navigation_light.png',
      ),
    );
  });
}

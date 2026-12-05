// Golden preview of the Machine Details screen top (Phase 3): header
// with back arrow, machine name, farm artwork and the
// dynamic status hero in ON / OFF / unknown states.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/theme/machine_detail_metrics.dart';
import 'package:yantrago/core/theme/machine_detail_theme.dart';
import 'package:yantrago/features/machines/widgets/details/detail_header.dart';
import 'package:yantrago/features/machines/widgets/details/detail_status_hero.dart';
import 'package:yantrago/features/machines/widgets/listing/machine_status_style.dart';

import '../support/golden_fonts.dart';

class _Screen extends StatelessWidget {
  final MachineOnOffStatus status;
  const _Screen({required this.status});

  @override
  Widget build(BuildContext context) {
    final colors = MachineDetailTheme.of(context);
    final text = switch (status) {
      MachineOnOffStatus.on => 'Machine Running',
      MachineOnOffStatus.off => 'Machine Stopped',
      MachineOnOffStatus.unknown => 'Status unavailable',
    };
    return ColoredBox(
      color: colors.pageBackground,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MachineDetailHeader(name: 'Shubham Hedau'),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MachineDetailDims.screenPadding,
            ),
            child: MachineStatusHero(
              status: status,
              statusText: text,
              lastUpdateText: 'Last connected: 8 d ago',
            ),
          ),
        ],
      ),
    );
  }
}

void main() {
  Future<void> pump(WidgetTester tester, MachineOnOffStatus status) async {
    tester.view.physicalSize = const Size(1080, 1320);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: Scaffold(body: _Screen(status: status)),
      ),
    );
    await tester.pump();
    // Wait for the farm-field PNG to finish decoding — otherwise the
    // golden races the image load and captures an empty artwork slot.
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pump();
  }

  testWidgets('golden: detail header and hero states', (tester) async {
    await pump(tester, MachineOnOffStatus.on);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/machine_detail_header_on.png'),
    );
    await pump(tester, MachineOnOffStatus.off);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/machine_detail_header_off.png'),
    );
    await pump(tester, MachineOnOffStatus.unknown);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/machine_detail_header_unknown.png'),
    );
  }, tags: 'golden');
}

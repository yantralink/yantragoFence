import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/machines/widgets/details/detail_control_button.dart';
import 'package:yantrago/features/machines/widgets/details/machine_detail_assets.dart';

import '../support/golden_fonts.dart';

void main() {
  testWidgets('contact sheet: every detail icon + control buttons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();
    const icons = [
      (MachineDetailAssets.power, 'power'),
      (MachineDetailAssets.powerOff, 'power-off'),
      (MachineDetailAssets.shieldCheck, 'shield-check'),
      (MachineDetailAssets.shieldAlert, 'shield-alert'),
      (MachineDetailAssets.batteryFull, 'battery-full'),
      (MachineDetailAssets.batteryLow, 'battery-low'),
      (MachineDetailAssets.plugZap, 'plug-zap'),
      (MachineDetailAssets.cable, 'cable'),
      (MachineDetailAssets.signal, 'signal'),
      (MachineDetailAssets.zap, 'zap'),
      (MachineDetailAssets.clock, 'clock'),
      (MachineDetailAssets.pencil, 'pencil'),
      (MachineDetailAssets.mapPin, 'map-pin'),
      (MachineDetailAssets.arrowLeft, 'arrow-left'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Expanded(
                  child: GridView.count(
                    crossAxisCount: 5,
                    children: [
                      for (final (asset, name) in icons)
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            MachineDetailIcon(
                              asset,
                              size: 28,
                              color: const Color(0xFF17212F),
                            ),
                            const SizedBox(height: 4),
                            Text(name, style: const TextStyle(fontSize: 10)),
                          ],
                        ),
                    ],
                  ),
                ),
                Builder(
                  builder: (ctx) => Row(
                    children: [
                      Expanded(
                        child: DetailControlButton.turnOn(
                          ctx,
                          label: 'Turn ON',
                          pending: false,
                          onPressed: () {},
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DetailControlButton.turnOff(
                          ctx,
                          label: 'Turn OFF',
                          pending: true,
                          onPressed: () {},
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/machine_detail_contact_sheet.png'),
    );
  }, tags: 'golden');
}

// Golden preview of the Android launcher icon, rendered from the real
// generated resources the way a launcher composes them: the adaptive
// icon is a 108dp layer stack (background colour + foreground inset 16%,
// per mipmap-anydpi-v26/ic_launcher.xml) masked to its centre 72dp.

@Tags(<String>['golden'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/golden_fonts.dart';

const _res = 'android/app/src/main/res';

/// Preview magnification — 1dp of icon is drawn as 2 logical pixels.
const double _scale = 2;
const double _layer = 108 * _scale;
const double _visible = 72 * _scale;
const double _foregroundInset = _layer * 0.16;

Color _launcherBackground() {
  final xml = File('$_res/values/colors.xml').readAsStringSync();
  final hex = RegExp(
    r'name="ic_launcher_background">#([0-9A-Fa-f]{6})<',
  ).firstMatch(xml)!.group(1)!;
  return Color(int.parse('FF$hex', radix: 16));
}

Widget _adaptiveIcon(ShapeBorder mask) => ClipPath(
  clipper: ShapeBorderClipper(shape: mask),
  child: SizedBox(
    width: _visible,
    height: _visible,
    child: OverflowBox(
      maxWidth: _layer,
      maxHeight: _layer,
      child: SizedBox(
        width: _layer,
        height: _layer,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            ColoredBox(color: _launcherBackground()),
            Padding(
              padding: const EdgeInsets.all(_foregroundInset),
              child: Image.memory(
                File(
                  '$_res/drawable-xxxhdpi/ic_launcher_foreground.png',
                ).readAsBytesSync(),
                fit: BoxFit.fill,
                filterQuality: FilterQuality.high,
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

Widget _tile(String caption, Widget icon) => Column(
  mainAxisSize: MainAxisSize.min,
  children: <Widget>[
    icon,
    const SizedBox(height: 10),
    const Text('YantraGO', style: TextStyle(color: Colors.white, fontSize: 16)),
    const SizedBox(height: 4),
    Text(caption, style: const TextStyle(color: Colors.white60, fontSize: 12)),
  ],
);

void main() {
  testWidgets('launcher icon — adaptive masks and legacy square', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(820, 280) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await loadRobotoForGoldens();

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: const Color(0xFF1B2430),
          body: Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: <Widget>[
                _tile('Adaptive — circle', _adaptiveIcon(const CircleBorder())),
                _tile(
                  'Adaptive — squircle',
                  _adaptiveIcon(
                    ContinuousRectangleBorder(
                      borderRadius: BorderRadius.circular(_visible * 0.55),
                    ),
                  ),
                ),
                _tile(
                  'Adaptive — rounded square',
                  _adaptiveIcon(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_visible * 0.22),
                    ),
                  ),
                ),
                _tile(
                  'Legacy (Android 7 and below)',
                  Image.memory(
                    File(
                      '$_res/mipmap-xxxhdpi/ic_launcher.png',
                    ).readAsBytesSync(),
                    width: _visible,
                    height: _visible,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Image decoding runs outside the fake clock — wait before capture.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/launcher_icon_preview.png'),
    );
  });
}

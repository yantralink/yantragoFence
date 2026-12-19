import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the vendored Roboto weights so golden previews render readable text
/// instead of the test font's blocks.
///
/// The fonts live in test/assets/fonts (copied from the Flutter SDK's
/// material fonts) because CI runners restore a cached SDK without the
/// material font artifacts, and vendoring also keeps golden rendering stable
/// across Flutter SDK upgrades. Tests run with the package root as the
/// working directory, so the relative path resolves on every platform.
Future<void> loadRobotoForGoldens() async {
  final font = FontLoader('Roboto');
  for (final weight in ['regular', 'medium', 'bold', 'black']) {
    font.addFont(
      Future.value(
        ByteData.sublistView(
          File('test/assets/fonts/roboto-$weight.ttf').readAsBytesSync(),
        ),
      ),
    );
  }
  await font.load();
}

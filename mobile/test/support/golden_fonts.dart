import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the SDK's Roboto weights so golden previews render readable text
/// instead of the test font's blocks.
Future<void> loadRobotoForGoldens() async {
  final configFile = File('.dart_tool/package_config.json');
  final packages =
      jsonDecode(configFile.readAsStringSync())['packages'] as List;
  final flutter = packages.firstWhere((p) => p['name'] == 'flutter');
  final root = Directory.fromUri(
    configFile.absolute.uri.resolve('${flutter['rootUri']}/'),
  ).parent.parent.path;
  final font = FontLoader('Roboto');
  for (final weight in ['regular', 'medium', 'bold', 'black']) {
    font.addFont(
      Future.value(
        ByteData.sublistView(
          File(
            '$root/bin/cache/artifacts/material_fonts/roboto-$weight.ttf',
          ).readAsBytesSync(),
        ),
      ),
    );
  }
  await font.load();
}

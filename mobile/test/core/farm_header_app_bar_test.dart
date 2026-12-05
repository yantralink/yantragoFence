import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/core/theme/profile_theme.dart';
import 'package:yantrago/core/widgets/farm_header_app_bar.dart';

void main() {
  Future<void> pump(WidgetTester tester, ThemeData theme) => tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Builder(
        builder: (context) => Scaffold(
          backgroundColor: farmPageBackground(context),
          appBar: FarmHeaderAppBar(
            title: const Text('Alerts'),
            actions: <Widget>[
              IconButton(icon: const Icon(Icons.tune), onPressed: () {}),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('shows title, actions and the farm-field artwork', (
    tester,
  ) async {
    await pump(tester, AppTheme.lightTheme);
    expect(find.text('Alerts'), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as AssetImage).assetName,
      'assets/images/farm_field_header.png',
    );
  });

  testWidgets('bar and page use the Profile / Machine Details background', (
    tester,
  ) async {
    for (final (theme, expected) in [
      (AppTheme.lightTheme, ProfileTheme.light.pageBackground),
      (AppTheme.darkTheme, ProfileTheme.dark.pageBackground),
    ]) {
      await pump(tester, theme);
      await tester.pumpAndSettle();
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        expected,
      );
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        expected,
      );
    }
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Guards the Phase 2 login asset integration: every supplied icon must
/// parse under flutter_svg and accept a currentColor tint, and the HD
/// header illustration must decode. Without this, a malformed or deleted
/// asset would only surface as a runtime crash on the login screen.
void main() {
  const icons = <String>[
    'user',
    'lock',
    'eye',
    'eye_off',
    'info',
    'shield_check',
    'arrow_right',
    'leaf',
    'check',
  ];

  for (final name in icons) {
    testWidgets('login icon $name renders with a tint', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TintedSvgIcon(
            'assets/icons/login/$name.svg',
            size: 24,
            color: Colors.white,
          ),
        ),
      );
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('login header illustration decodes', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Image(image: AssetImage('assets/images/login_header_farm.png')),
      ),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

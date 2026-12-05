import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:yantrago/core/widgets/tinted_svg_icon.dart';

/// Guards the Phase 2 profile/splash asset integration: every supplied
/// row icon must parse under flutter_svg and accept a currentColor tint,
/// the splash brand mark and bottom-field images must decode, and the
/// existing farm_field_header must still resolve for the Profile header.
void main() {
  const icons = <String>[
    'user',
    'bell',
    'globe',
    'shield',
    'history',
    'support',
    'privacy',
    'trash',
    'logout',
    'chevron-right',
  ];

  for (final name in icons) {
    testWidgets('profile icon $name renders with a tint', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TintedSvgIcon(
            'assets/icons/profile/$name.svg',
            size: 26,
            color: const Color(0xFF2563EB),
          ),
        ),
      );
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  const images = <String>[
    'assets/images/farm_field_header.png',
    'assets/images/splash_brand_mark.png',
    'assets/images/splash_field_bottom.png',
  ];

  for (final path in images) {
    testWidgets('image $path decodes', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: Image(image: AssetImage(path))),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}

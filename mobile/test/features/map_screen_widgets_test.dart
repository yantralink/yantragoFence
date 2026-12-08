import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/config/theme.dart';
import 'package:yantrago/features/machines/widgets/environmental_strip.dart';
import 'package:yantrago/features/machines/widgets/map_location_card.dart';
import 'package:yantrago/features/machines/widgets/map_overlay_widgets.dart';
import 'package:yantrago/features/machines/widgets/map_speed_gauge.dart';
import 'package:yantrago/models/weather.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

void main() {
  group('MapStatusChip', () {
    testWidgets('renders label and dot', (tester) async {
      await _pump(
        tester,
        const MapStatusChip(label: 'Moving', dotColor: Colors.green),
      );
      expect(find.text('Moving'), findsOneWidget);
    });
  });

  group('MapZoomPill', () {
    testWidgets('zoom callbacks fire', (tester) async {
      var zoomedIn = false, zoomedOut = false;
      await _pump(
        tester,
        MapZoomPill(
          onZoomIn: () => zoomedIn = true,
          onZoomOut: () => zoomedOut = true,
        ),
      );
      await tester.tap(find.byIcon(Icons.add));
      await tester.tap(find.byIcon(Icons.remove));
      expect(zoomedIn, isTrue);
      expect(zoomedOut, isTrue);
    });
  });

  group('MapSpeedGauge', () {
    testWidgets('renders value and unit', (tester) async {
      await _pump(
        tester,
        const MapSpeedGauge(valueLabel: '36', unitLabel: 'km/h'),
      );
      expect(find.text('36'), findsOneWidget);
      expect(find.text('km/h'), findsOneWidget);
    });
  });

  group('EnvironmentalStrip', () {
    testWidgets('renders all three items', (tester) async {
      await _pump(
        tester,
        const EnvironmentalStrip(
          weather: Weather(
            conditionCode: 800,
            conditionIcon: '01d',
            temperatureCelsius: 24,
            windSpeedKph: 11.9,
          ),
          isLoading: false,
        ),
      );
      expect(find.text('Clear'), findsOneWidget);
      expect(find.text('24°C'), findsOneWidget);
      expect(find.text('11.9 km/h'), findsOneWidget);
    });
  });

  group('MapLocationCard', () {
    testWidgets('renders address and updated label', (tester) async {
      await _pump(
        tester,
        const MapLocationCard(
          locationLabel: 'LOCATION',
          address: 'Mahatma Gandhi Road, Bengaluru',
          updatedLabel: 'Updated 1s ago',
          latitude: 12.97,
          longitude: 77.59,
        ),
      );
      expect(find.text('LOCATION'), findsOneWidget);
      expect(find.text('Mahatma Gandhi Road, Bengaluru'), findsOneWidget);
      expect(find.text('Updated 1s ago'), findsOneWidget);
      expect(find.byIcon(Icons.share_outlined), findsOneWidget);
    });
  });
}

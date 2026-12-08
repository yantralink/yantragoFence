import 'package:flutter/material.dart';
import 'package:yantrago/core/theme/app_spacing.dart';
import 'package:yantrago/features/machines/widgets/environmental_strip.dart';
import 'package:yantrago/features/machines/widgets/map_location_card.dart';
import 'package:yantrago/features/machines/widgets/theft_protection_card.dart';
import 'package:yantrago/features/machines/widgets/weather_forecast_card.dart';
import 'package:yantrago/l10n/l10n.dart';
import 'package:yantrago/models/daily_forecast.dart';
import 'package:yantrago/models/weather.dart';

/// Below-map info panel for the machine location map screen —
/// environmental strip, weather forecast, location card, and the
/// Theft Protection card.
///
/// The machine/fence status pills and Set Schedule action were removed
/// per the Location screen UI refinement: machine control lives on the
/// Machine Details screen, and duplication here crowded the panel.
class MapInfoPanel extends StatelessWidget {
  final String machineId;

  final String address;
  final String updatedLabel;
  final double latitude;
  final double longitude;

  /// Real weather for the strip — null renders the unavailable state.
  final Weather? weather;
  final bool weatherLoading;

  /// Grouped daily forecast rows (local calendar days). Empty +
  /// [forecastLoading] false renders the card's unavailable state.
  final List<DailyForecast> forecastDays;
  final bool forecastLoading;

  /// Strip tap handler (opens the weather details sheet). Null =
  /// non-interactive strip.
  final VoidCallback? onWeatherTap;

  const MapInfoPanel({
    super.key,
    required this.machineId,
    required this.address,
    required this.updatedLabel,
    required this.latitude,
    required this.longitude,
    required this.weather,
    required this.weatherLoading,
    this.forecastDays = const <DailyForecast>[],
    this.forecastLoading = false,
    this.onWeatherTap,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          EnvironmentalStrip(
            weather: weather,
            isLoading: weatherLoading,
            onTap: onWeatherTap,
          ),
          // Expandable 5-day forecast — sits directly below current
          // weather and above machine controls. Expansion is local
          // card state; it never triggers a fetch.
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: WeatherForecastCard(
              status: forecastLoading
                  ? WeatherForecastStatus.loading
                  : forecastDays.isEmpty
                  ? WeatherForecastStatus.unavailable
                  : WeatherForecastStatus.ready,
              days: forecastDays,
            ),
          ),
          // The forecast card's bottom padding (xs) plus this gap gives
          // the same sm separation the other card pairs use, so spacing
          // stays consistent after the action pills were removed.
          const SizedBox(height: AppSpacing.xs),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: MapLocationCard(
              locationLabel: l10n.locationLabel,
              address: address,
              updatedLabel: updatedLabel,
              latitude: latitude,
              longitude: longitude,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: TheftProtectionCard(machineId: machineId),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }
}

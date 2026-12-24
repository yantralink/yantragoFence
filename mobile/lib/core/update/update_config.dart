/// Remote-config driven app-update policy — immutable model, safe defaults
/// and validation per docs/FORCE_UPDATE_IMPLEMENTATION_PLAN.md section 3.
///
/// Every value is whole, nonnegative and cross-checked. A malformed or
/// inconsistent policy is rejected as a unit — we never mix fields or
/// enforce half a policy. Defaults keep the feature fully off so a missing
/// Firebase installation is harmless.
library;

/// Maximum version code accepted by Android (Play bound).
const int kMaxAndroidVersionCode = 2100000000;

/// Raw six-parameter policy exactly as published in Remote Config.
/// Construct only through [UpdatePolicy.tryParse] or [UpdatePolicy.disabled].
class UpdatePolicy {
  final bool masterEnabled;
  final int minBuild;
  final int latestBuild;
  final bool forceEnabled;
  final bool optionalEnabled;
  final int reminderHours;

  const UpdatePolicy._({
    required this.masterEnabled,
    required this.minBuild,
    required this.latestBuild,
    required this.forceEnabled,
    required this.optionalEnabled,
    required this.reminderHours,
  });

  /// The safe default: feature fully off, nothing is ever enforced.
  static const UpdatePolicy disabled = UpdatePolicy._(
    masterEnabled: false,
    minBuild: 0,
    latestBuild: 0,
    forceEnabled: false,
    optionalEnabled: false,
    reminderHours: 24,
  );

  bool get isEffectivelyDisabled => !masterEnabled;

  /// Parses loosely-typed remote values into a validated policy.
  ///
  /// Returns null — reject as a unit — when any value is malformed, the
  /// build ordering is inconsistent, or an enabled mode lacks its threshold.
  /// Booleans must be actual booleans: the strings "true"/"false" are not
  /// silently coerced, because a type mismatch signals a broken template.
  static UpdatePolicy? tryParse({
    required Object? masterEnabled,
    required Object? minBuild,
    required Object? latestBuild,
    required Object? forceEnabled,
    required Object? optionalEnabled,
    required Object? reminderHours,
  }) {
    if (masterEnabled is! bool ||
        forceEnabled is! bool ||
        optionalEnabled is! bool) {
      return null;
    }
    final min = _asValidBuild(minBuild);
    final latest = _asValidBuild(latestBuild);
    final reminder = _asValidReminder(reminderHours);
    if (min == null || latest == null || reminder == null) return null;
    if (min > latest) return null;
    // An enabled enforcement mode without its threshold is contradictory.
    if (forceEnabled && min <= 0) return null;
    if (optionalEnabled && latest <= 0) return null;
    if (!masterEnabled) return UpdatePolicy.disabled;
    return UpdatePolicy._(
      masterEnabled: true,
      minBuild: min,
      latestBuild: latest,
      forceEnabled: forceEnabled,
      optionalEnabled: optionalEnabled,
      reminderHours: reminder,
    );
  }

  static int? _asValidBuild(Object? value) {
    if (value is! num) return null;
    if (value % 1 != 0) return null; // whole codes only
    if (value < 0 || value > kMaxAndroidVersionCode) return null;
    return value.toInt();
  }

  static int? _asValidReminder(Object? value) {
    if (value is! num) return null;
    if (value % 1 != 0) return null;
    if (value < 1 || value > 168) return null;
    return value.toInt();
  }
}

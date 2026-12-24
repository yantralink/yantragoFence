/// Optional-update dismissal persistence.
///
/// Per the plan: persist the offered build and dismissal timestamp locally,
/// remind after the policy's reminder window (24h default), and let a newer
/// eligible offer prompt sooner. Dismissal never suppresses mandatory
/// updates — this store is only consulted for optional prompts.
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'update_decision.dart';

const String _kBuildKey = 'update_dismissed_build';
const String _kAtKey = 'update_dismissed_at_ms';

/// One recorded dismissal.
class DismissalRecord {
  final int offeredBuild;
  final DateTime dismissedAt;

  const DismissalRecord({
    required this.offeredBuild,
    required this.dismissedAt,
  });
}

/// Abstracted so tests and the controller avoid the platform channel.
abstract class UpdateDismissalStore {
  Future<DismissalRecord?> read();
  Future<void> write(DismissalRecord record);
  Future<void> clear();
}

/// SharedPreferences-backed implementation. Corrupted or partial values
/// read as "no record" — a broken store must never suppress prompts
/// forever, and never crash the gate.
class SharedPrefsUpdateDismissalStore implements UpdateDismissalStore {
  final SharedPreferences _prefs;
  SharedPrefsUpdateDismissalStore(this._prefs);

  @override
  Future<DismissalRecord?> read() async {
    try {
      final build = _prefs.getInt(_kBuildKey);
      final atMs = _prefs.getInt(_kAtKey);
      if (build == null || atMs == null || build <= 0 || atMs <= 0) {
        return null;
      }
      return DismissalRecord(
        offeredBuild: build,
        dismissedAt: DateTime.fromMillisecondsSinceEpoch(atMs),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(DismissalRecord record) async {
    try {
      await _prefs.setInt(_kBuildKey, record.offeredBuild);
      await _prefs.setInt(_kAtKey, record.dismissedAt.millisecondsSinceEpoch);
    } catch (_) {
      // Persistence failure means the prompt may reappear sooner — the
      // safe direction.
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _prefs.remove(_kBuildKey);
      await _prefs.remove(_kAtKey);
    } catch (_) {}
  }
}

/// In-memory store for tests.
class MemoryUpdateDismissalStore implements UpdateDismissalStore {
  DismissalRecord? record;

  @override
  Future<DismissalRecord?> read() async => record;

  @override
  Future<void> write(DismissalRecord value) async {
    record = value;
  }

  @override
  Future<void> clear() async {
    record = null;
  }
}

/// Pure suppression rule. Returns true when the optional prompt for
/// [decision] must stay hidden because the user already dismissed this
/// exact offer within the reminder window.
///
/// A newer offer (different build) always prompts again. Records dated in
/// the future suppress — clock rollback must not spam the user.
bool isOptionalSuppressed({
  required UpdateDecision decision,
  required DismissalRecord? record,
  required int reminderHours,
  required DateTime now,
}) {
  if (decision.action != UpdateAction.optional) return false;
  final offered = decision.offeredBuild;
  if (offered == null || record == null) return false;
  if (record.offeredBuild != offered) return false;
  final due = record.dismissedAt.add(Duration(hours: reminderHours));
  return now.isBefore(due);
}

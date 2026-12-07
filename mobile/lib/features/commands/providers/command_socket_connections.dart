import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Registry of machine ids whose command-status socket is currently
/// connected. Written by `CommandSocketController`, read by the command
/// polling loop — while the live channel is up, polling backs off to a
/// slow safety-net cadence (Phase 3).
///
/// Kept in its own file so both providers can share it without a circular
/// import.
final connectedCommandSocketsProvider = StateProvider<Set<String>>(
  (ref) => const {},
);

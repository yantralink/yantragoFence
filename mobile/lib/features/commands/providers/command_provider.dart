import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yantrago/core/config/app_config.dart';
import 'package:yantrago/core/network/api_client.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/commands/providers/command_socket_connections.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/models/command.dart';
import 'package:yantrago/models/command_status_update.dart';

/// Thrown when the backend refuses a command because another command is
/// still open on the machine (409 COMMAND_IN_PROGRESS, Phase 2). Distinct
/// type so callers can show a localized "already in progress" message.
class CommandInProgressException implements Exception {
  @override
  String toString() => 'CommandInProgressException';
}

/// Command provider — sends ON/OFF commands and tracks command status.
///
/// Per AGENTS.md rule 5: never assume a command succeeded until ACK is received.
/// Per AGENTS.md rule 6: all commands must be auditable.
class CommandNotifier extends StateNotifier<CommandState> {
  final Dio _dio;

  /// Called exactly once with (machineId, terminalStatus) the first time
  /// the tracked command becomes terminal — no matter which channel
  /// reported it (live socket or polling). The wiring decides what to
  /// refresh: DONE also changes machine state, FAILED/TIMEOUT do not.
  final void Function(String machineId, String terminalStatus)?
  onCommandTerminal;

  /// True while the live command socket for the machine is connected —
  /// polling then backs off to a slow safety-net cadence because the
  /// socket is expected to deliver the status. Injected so the notifier
  /// never reads providers itself.
  final bool Function(String machineId)? isLiveChannelConnected;

  /// Jitter source in [0,1) for the poll schedule — spread so thousands
  /// of apps do not ask in the same instant. Tests pass a fixed value.
  final double Function() jitter;

  /// How long a command is followed before the busy state is cleared.
  /// Server timeout (60 s) + sweep interval (10 s) + 15 s margin — the
  /// app must still be watching when TIMEOUT becomes visible.
  final Duration followWindow;

  /// Growing poll delays before the steady cadence: 2, 3, 5, 8 seconds.
  final List<Duration> backoffSteps;

  /// Poll cadence once the backoff steps are exhausted.
  final Duration steadyPollDelay;

  /// Poll cadence while the live channel is connected (safety net only).
  final Duration connectedPollDelay;

  CommandNotifier(
    this._dio, {
    this.onCommandTerminal,
    this.isLiveChannelConnected,
    double Function()? jitter,
    this.followWindow = const Duration(seconds: 85),
    this.backoffSteps = const [
      Duration(seconds: 2),
      Duration(seconds: 3),
      Duration(seconds: 5),
      Duration(seconds: 8),
    ],
    this.steadyPollDelay = const Duration(seconds: 10),
    this.connectedPollDelay = const Duration(seconds: 10),
  }) : jitter = jitter ?? Random().nextDouble,
       super(const CommandState());

  /// Sends a command (FENCING_ON / FENCING_OFF) to a machine.
  ///
  /// Throws [CommandInProgressException] when the backend refuses the
  /// command because another command is still open on the machine (409
  /// COMMAND_IN_PROGRESS) — callers show a distinct localized message for
  /// it and never the raw error text.
  Future<void> sendCommand({
    required String machineId,
    required String imei,
    required String commandType,
  }) async {
    try {
      final response = await _dio.post(
        '/api/v1/commands',
        data: {
          'machineId': machineId,
          'imei': imei,
          'commandType': commandType,
        },
      );
      final command = Command.fromJson(response.data as Map<String, dynamic>);
      state = CommandState(lastCommand: command, pending: true);
      unawaited(_followUntilTerminal(command));
    } on DioException catch (e) {
      final data = e.response?.data;
      if (e.response?.statusCode == 409 &&
          data is Map<String, dynamic> &&
          data['code'] == 'COMMAND_IN_PROGRESS') {
        throw CommandInProgressException();
      }
      rethrow;
    }
  }

  /// Follows a sent command over REST until it reaches a terminal status.
  ///
  /// The command socket only lives while Machine Details is open and a
  /// push can be disabled or delayed, so neither is guaranteed to report
  /// the acknowledgement — for example when the user returns to the
  /// machine list before the device replies. Stops as soon as another
  /// channel has already delivered the terminal status.
  Future<void> _followUntilTerminal(Command command) async {
    var elapsed = Duration.zero;
    var step = 0;
    while (elapsed < followWindow) {
      final delay = _pollDelay(step, command.machineId);
      await Future<void>.delayed(delay);
      elapsed += delay;
      step++;
      if (!mounted) return;
      final last = state.lastCommand;
      if (last == null || last.id != command.id || last.isTerminal) return;
      try {
        final response = await _dio.get(
          '${AppConfig.commandsEndpoint}/${command.id}/status',
        );
        if (!mounted) return;
        final data = response.data as Map<String, dynamic>;
        final status = data['status'] as String?;
        if (status == null || status == state.lastCommand?.status) continue;
        applyStatusUpdate(
          CommandStatusUpdate(
            commandId: command.id,
            machineId: command.machineId,
            status: status,
            attemptCount:
                (data['attemptCount'] as num?)?.toInt() ?? last.attemptCount,
            error: data['lastError'] as String?,
          ),
        );
      } on DioException catch (e) {
        // Rate limited: honor Retry-After before the next poll instead of
        // hammering the server. Any other failure is transient — the next
        // check retries.
        if (e.response?.statusCode == 429) {
          final retryAfterSeconds = int.tryParse(
            e.response?.headers.value('retry-after') ?? '',
          );
          if (retryAfterSeconds != null && retryAfterSeconds > 0) {
            final wait = Duration(seconds: retryAfterSeconds);
            await Future<void>.delayed(wait);
            elapsed += wait;
          }
        }
      }
    }
    // The follow window ended without a terminal status from any channel.
    // Clear the busy state so the button is not stuck forever — the
    // backend still owns the command's real outcome and Phase 2 refuses
    // a duplicate while it is genuinely open.
    if (!mounted) return;
    final last = state.lastCommand;
    if (last != null && last.id == command.id && !last.isTerminal) {
      clearPending();
    }
  }

  /// Delay before poll [step]: growing backoff 2, 3, 5, 8, then 10 s
  /// repeating, each with ±20% random spread. While the live channel is
  /// connected the socket is expected to deliver the status, so polling
  /// drops to a flat 10 s safety net.
  @visibleForTesting
  Duration pollDelayFor(int step, String machineId) =>
      _pollDelay(step, machineId);

  Duration _pollDelay(int step, String machineId) {
    final connected = isLiveChannelConnected?.call(machineId) ?? false;
    final base = connected
        ? connectedPollDelay
        : step < backoffSteps.length
        ? backoffSteps[step]
        : steadyPollDelay;
    final factor = 1 + (jitter() * 0.4 - 0.2);
    return Duration(microseconds: (base.inMicroseconds * factor).round());
  }

  /// Applies a status update from any channel (live socket or polling).
  /// Only updates if it matches the last sent command.
  ///
  /// Fires [onCommandTerminal] exactly once — the first time the command
  /// becomes terminal — so a completion reported by both the socket and
  /// the poll refreshes the machine a single time (Phase 3).
  void applyStatusUpdate(CommandStatusUpdate update) {
    final last = state.lastCommand;
    if (last == null || last.id != update.commandId) {
      // Not the command this app sent — e.g. fired by a schedule or sent
      // from another device. A terminal frame is then the ONLY completion
      // signal the app ever gets for it, so it still refreshes (Phase 3).
      // Non-terminal updates carry no completion information and are dropped.
      if (update.status == 'DONE' ||
          update.status == 'FAILED' ||
          update.status == 'TIMEOUT') {
        onCommandTerminal?.call(update.machineId, update.status);
      }
      return;
    }
    final wasTerminal = last.isTerminal;
    final updated = last.copyWith(
      status: update.status,
      attemptCount: update.attemptCount,
      lastError: update.error,
      completedAt:
          (update.status == 'DONE' ||
              update.status == 'FAILED' ||
              update.status == 'TIMEOUT')
          ? DateTime.now()
          : null,
    );
    state = CommandState(lastCommand: updated, pending: !updated.isTerminal);
    if (!wasTerminal && updated.isTerminal) {
      onCommandTerminal?.call(updated.machineId, updated.status);
    }
  }

  /// Seeds the last command for testing — no network call.
  @visibleForTesting
  void seedLastCommand(Command c) {
    state = CommandState(lastCommand: c, pending: !c.isTerminal);
  }

  /// Clears the pending flag so the UI stops showing a busy state.
  /// Used as a safety timeout when no ACK arrives via the WebSocket.
  void clearPending() {
    final last = state.lastCommand;
    if (last == null) return;
    state = CommandState(lastCommand: last, pending: false);
  }
}

class CommandState {
  final Command? lastCommand;
  final bool pending;

  const CommandState({this.lastCommand, this.pending = false});
}

/// What a terminal command refreshes, in the single place that decides it
/// (Phase 3): history always changes — it records the command's outcome.
/// The machine itself only changed when the command actually completed;
/// FAILED/TIMEOUT leaves the machine state untouched. Shared by the
/// provider wiring and tests so they cannot drift apart.
void refreshAfterCommandTerminal(Ref ref, String machineId, String status) {
  ref.invalidate(commandHistoryProvider);
  ref.invalidate(machineCommandHistoryProvider(machineId));
  if (status == 'DONE') {
    ref.invalidate(machineDetailProvider(machineId));
    ref.invalidate(machineListProvider);
  }
}

final commandProvider = StateNotifierProvider<CommandNotifier, CommandState>((
  ref,
) {
  return CommandNotifier(
    ref.watch(apiClientProvider),
    onCommandTerminal: (machineId, status) =>
        refreshAfterCommandTerminal(ref, machineId, status),
    isLiveChannelConnected: (machineId) =>
        ref.read(connectedCommandSocketsProvider).contains(machineId),
  );
});

/// Command history state — accumulated pages of commands.
class CommandHistoryState {
  final List<Command> commands;
  final bool hasMore;
  final bool loadingMore;

  const CommandHistoryState({
    this.commands = const [],
    this.hasMore = false,
    this.loadingMore = false,
  });
}

/// Command history notifier — fetches commands newest first, one page at
/// a time. Without a machine ID it covers the current tenant; with one it
/// uses the backend's machineId filter.
///
/// Calls GET /api/v1/commands which the backend scopes to the caller's
/// organization from the JWT.
/// Per AGENTS.md rule 22: no direct API calls from widgets — go through a provider.
class CommandHistoryNotifier
    extends StateNotifier<AsyncValue<CommandHistoryState>> {
  CommandHistoryNotifier(this._dio, [this._machineId])
    : super(const AsyncValue.loading());

  final Dio _dio;
  final String? _machineId;
  static const int _pageSize = 20;
  int _page = 0;

  Future<void> load() async {
    state = const AsyncValue.loading();
    try {
      final result = await _fetchPage(0);
      _page = 0;
      state = AsyncValue.data(
        CommandHistoryState(commands: result.commands, hasMore: result.hasMore),
      );
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Appends the next page. Rethrows on failure so the page can show a
  /// snackbar; already-loaded commands are kept.
  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (current == null || !current.hasMore || current.loadingMore) return;
    state = AsyncValue.data(
      CommandHistoryState(
        commands: current.commands,
        hasMore: current.hasMore,
        loadingMore: true,
      ),
    );
    try {
      final result = await _fetchPage(_page + 1);
      _page++;
      state = AsyncValue.data(
        CommandHistoryState(
          commands: <Command>[...current.commands, ...result.commands],
          hasMore: result.hasMore,
        ),
      );
    } catch (_) {
      state = AsyncValue.data(
        CommandHistoryState(
          commands: current.commands,
          hasMore: current.hasMore,
        ),
      );
      rethrow;
    }
  }

  Future<({List<Command> commands, bool hasMore})> _fetchPage(int page) async {
    final queryParameters = <String, dynamic>{
      'page': page,
      'size': _pageSize,
      'sort': 'createdAt,desc',
    };
    final machineId = _machineId;
    if (machineId != null) {
      queryParameters['machineId'] = machineId;
    }
    final response = await _dio.get(
      AppConfig.commandsEndpoint,
      queryParameters: queryParameters,
    );
    final data = response.data;
    if (data is Map<String, dynamic>) {
      final List<dynamic> list = data['content'] as List? ?? const [];
      final int number = (data['number'] as num?)?.toInt() ?? page;
      final int totalPages = (data['totalPages'] as num?)?.toInt() ?? 1;
      return (
        commands: list
            .map((c) => Command.fromJson(c as Map<String, dynamic>))
            .toList(),
        hasMore: number + 1 < totalPages,
      );
    }
    final List<dynamic> list = data as List;
    return (
      commands: list
          .map((c) => Command.fromJson(c as Map<String, dynamic>))
          .toList(),
      hasMore: false,
    );
  }
}

final commandHistoryProvider =
    StateNotifierProvider.autoDispose<
      CommandHistoryNotifier,
      AsyncValue<CommandHistoryState>
    >((ref) {
      final notifier = CommandHistoryNotifier(ref.watch(apiClientProvider));
      if (ref.watch(currentUserProvider) != null) {
        notifier.load();
      }
      return notifier;
    });

final machineCommandHistoryProvider = StateNotifierProvider.autoDispose
    .family<CommandHistoryNotifier, AsyncValue<CommandHistoryState>, String>((
      ref,
      machineId,
    ) {
      final notifier = CommandHistoryNotifier(
        ref.watch(apiClientProvider),
        machineId,
      );
      if (ref.watch(currentUserProvider) != null) {
        notifier.load();
      }
      return notifier;
    });

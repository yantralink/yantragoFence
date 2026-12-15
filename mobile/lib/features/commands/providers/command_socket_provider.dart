import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:stomp_dart_client/stomp.dart';
import 'package:stomp_dart_client/stomp_config.dart';
import 'package:stomp_dart_client/stomp_frame.dart';
import 'package:yantrago/core/auth/auth_state.dart';
import 'package:yantrago/core/auth/token_manager.dart';
import 'package:yantrago/core/websocket/reconnect_backoff.dart';
import 'package:yantrago/core/config/app_config.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/commands/providers/command_socket_connections.dart';
import 'package:yantrago/models/command_status_update.dart';

/// Real-time command status socket controller.
///
/// Mirrors `NotificationSocketController` (notification plan Phase 4):
/// - Own `StompClient` connecting to `${AppConfig.wsBaseUrl}`
/// - Authorization header (Bearer token) for authentication (SEC-09)
/// - 5s reconnect `Timer`
/// - `_disposed` guard
/// - Sealed state class
///
/// Subscribes to `/topic/command/{machineId}` and applies incoming
/// `CommandStatusUpdate`s to the shared `commandProvider`, then invalidates
/// `commandHistoryProvider` so the REST history re-fetches.
class CommandSocketController extends StateNotifier<CommandSocketState> {
  final Ref _ref;
  final String machineId;
  final bool _autoConnect;

  StompClient? _client;
  Timer? _reconnectTimer;
  final ReconnectBackoff _backoff = ReconnectBackoff();
  bool _disposed = false;

  CommandSocketController(this._ref, this.machineId, {bool autoConnect = true})
    : _autoConnect = autoConnect,
      super(const CommandSocketState.disconnected()) {
    if (_autoConnect) {
      _init();
    }
  }

  void _init() {
    // Listen to auth state changes — connect on auth, disconnect on logout.
    // ref.listen auto-disposes when this provider is disposed.
    _ref.listen<AuthState>(authStateProvider, (prev, next) {
      if (next is Authenticated) {
        connect();
      } else if (next is Unauthenticated || next is AuthInitial) {
        disconnect();
      }
    });

    // Auto-connect if already authenticated at init time
    final currentState = _ref.read(authStateProvider);
    if (currentState is Authenticated) {
      connect();
    }
  }

  /// Connects to the WebSocket and subscribes to the command status topic.
  Future<void> connect() async {
    if (_disposed) return;
    if (_client?.connected == true) return; // genuinely connected
    // A client whose connection dropped is still "active" — tear it down
    // so the reconnect below builds a fresh client with a fresh token.
    // (The library's own auto-reconnect is disabled via reconnectDelay:
    // zero — it would otherwise loop forever on the frozen, stale token.)
    _client?.deactivate();
    _client = null;

    state = const CommandSocketState.connecting();

    final token = await TokenManager.getValidAccessToken();
    if (token == null) {
      state = const CommandSocketState.disconnected();
      // Token missing or refresh failed (e.g. offline) — keep retrying
      // with backoff; logout cancels the timer via disconnect().
      _scheduleReconnect();
      return;
    }

    // SEC-09: pass token via Authorization header only — never via URL query
    // parameter (URL tokens leak through proxy/access logs).
    final wsUrl = AppConfig.wsBaseUrl;

    _client = StompClient(
      config: StompConfig(
        url: wsUrl,
        // Disable the library's internal reconnect: it reuses the frozen
        // connect headers (stale token) and bypasses our backoff.
        reconnectDelay: Duration.zero,
        stompConnectHeaders: {'Authorization': 'Bearer $token'},
        webSocketConnectHeaders: {'Authorization': 'Bearer $token'},
        onConnect: (frame) {
          _backoff.reset();
          _onConnect();
        },
        onDisconnect: (frame) {
          state = const CommandSocketState.disconnected();
          _markConnected(false);
          _scheduleReconnect();
        },
        onStompError: (frame) {
          state = CommandSocketState.error('STOMP error: ${frame.body}');
          _markConnected(false);
          _scheduleReconnect();
        },
        onWebSocketError: (error) {
          state = CommandSocketState.error('WebSocket error: $error');
          _markConnected(false);
          _scheduleReconnect();
        },
        onWebSocketDone: () {
          // Heartbeat-timeout and silent TCP drops surface here, not in
          // onDisconnect — without this the socket never reconnects.
          state = const CommandSocketState.disconnected();
          _markConnected(false);
          _scheduleReconnect();
        },
      ),
    );
    _client?.activate();
  }

  void _onConnect() {
    state = const CommandSocketState.connected();
    _markConnected(true);

    // Subscribe to the machine-specific command status topic
    _client?.subscribe(
      destination: AppConfig.wsTopicCommand(machineId),
      callback: handleCommandStatusFrame,
    );

    // REST refresh on (re)connect — invalidate provider to re-fetch
    _ref.invalidate(commandHistoryProvider);
    _ref.invalidate(machineCommandHistoryProvider(machineId));
  }

  /// Maintains the shared registry of connected command sockets — the
  /// command poll loop reads it to drop to a slow safety-net cadence
  /// while the live channel is up (Phase 3).
  void _markConnected(bool connected) {
    try {
      final notifier = _ref.read(connectedCommandSocketsProvider.notifier);
      final current = _ref.read(connectedCommandSocketsProvider);
      if (connected) {
        notifier.state = {...current, machineId};
      } else if (current.contains(machineId)) {
        notifier.state = {...current}..remove(machineId);
      }
    } on StateError {
      // The container is being torn down — the registry dies with it, so
      // skipping the update is correct. Disposal order is not guaranteed.
    }
  }

  @visibleForTesting
  void handleCommandStatusFrame(StompFrame frame) {
    try {
      if (frame.body == null) return;
      final json = jsonDecode(frame.body!) as Map<String, dynamic>;
      final update = CommandStatusUpdate.fromJson(json);
      if (update.machineId != machineId) return;
      // Apply the status only — refreshing is decided in exactly one
      // place: the terminal-completion funnel in CommandNotifier
      // (Phase 3), which fires once no matter which channel reported.
      _ref.read(commandProvider.notifier).applyStatusUpdate(update);
    } catch (e) {
      // Never surface raw exceptions to the UI — log and swallow.
      // SEC-08: Don't log exception details — may contain command data.
      debugPrint('CommandSocket: failed to handle status frame');
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_backoff.next(), () {
      connect();
    });
  }

  /// Disconnects from the WebSocket.
  void disconnect() {
    _backoff.reset();
    _reconnectTimer?.cancel();
    _client?.deactivate();
    _client = null;
    state = const CommandSocketState.disconnected();
    _markConnected(false);
  }

  @override
  void dispose() {
    _disposed = true;
    _markConnected(false);
    _reconnectTimer?.cancel();
    _client?.deactivate();
    super.dispose();
  }
}

/// WebSocket connection state.
sealed class CommandSocketState {
  const CommandSocketState();

  const factory CommandSocketState.disconnected() = _Disconnected;
  const factory CommandSocketState.connecting() = _Connecting;
  const factory CommandSocketState.connected() = _Connected;
  const factory CommandSocketState.error(String message) = _Error;
}

class _Disconnected extends CommandSocketState {
  const _Disconnected();
}

class _Connecting extends CommandSocketState {
  const _Connecting();
}

class _Connected extends CommandSocketState {
  const _Connected();
}

class _Error extends CommandSocketState {
  final String message;
  const _Error(this.message);
}

/// Provider for the command status socket controller.
///
/// autoDispose + family: one socket per machine, scoped to the page that
/// watches it. Disposes (and disconnects) when the page is no longer mounted.
final commandSocketProvider = StateNotifierProvider.autoDispose
    .family<CommandSocketController, CommandSocketState, String>(
      (ref, machineId) => CommandSocketController(ref, machineId),
    );

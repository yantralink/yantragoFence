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
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/machine_telemetry_provider.dart';
import 'package:yantrago/models/telemetry.dart';

/// Real-time telemetry socket controller.
///
/// Mirrors `CommandSocketController` (notification plan Phase 4 pattern):
/// - Own `StompClient` connecting to `${AppConfig.wsBaseUrl}`
/// - Authorization header (Bearer token) for authentication (SEC-09)
/// - 5s reconnect `Timer`
/// - `_disposed` guard
///
/// Subscribes to `/topic/telemetry/{machineId}` and holds the latest
/// [Telemetry] pushed by the backend as its state, so the machine details
/// screen shows ACC (ignition), battery, GSM, and voltage changes live —
/// no pull-to-refresh needed. State is null until the first frame arrives;
/// widgets fall back to the REST snapshot until then.
class TelemetrySocketController extends StateNotifier<Telemetry?> {
  final Ref _ref;
  final String machineId;
  final bool _autoConnect;

  StompClient? _client;
  Timer? _reconnectTimer;
  final ReconnectBackoff _backoff = ReconnectBackoff();
  bool _disposed = false;
  String? _lastFencingState;
  bool? _lastIgnitionOn;

  TelemetrySocketController(
    this._ref,
    this.machineId, {
    bool autoConnect = true,
  }) : _autoConnect = autoConnect,
       super(null) {
    if (_autoConnect) {
      _init();
    }
  }

  void _init() {
    // Listen to auth state changes — connect on auth, disconnect on logout.
    _ref.listen<AuthState>(authStateProvider, (prev, next) {
      if (next is Authenticated) {
        connect();
      } else if (next is Unauthenticated || next is AuthInitial) {
        disconnect();
      }
    });

    final currentState = _ref.read(authStateProvider);
    if (currentState is Authenticated) {
      connect();
    }
  }

  Future<void> connect() async {
    if (_disposed) return;
    if (_client?.connected == true) return; // genuinely connected
    // A client whose connection dropped is still "active" — tear it down
    // so the reconnect below builds a fresh client with a fresh token.
    // (The library's own auto-reconnect is disabled via reconnectDelay:
    // zero — it would otherwise loop forever on the frozen, stale token.)
    _client?.deactivate();
    _client = null;

    final token = await TokenManager.getValidAccessToken();
    if (token == null) {
      // Token missing or refresh failed (e.g. offline) — keep retrying
      // with backoff; logout cancels the timer via disconnect().
      _scheduleReconnect();
      return;
    }

    // SEC-09: pass token via Authorization header only — never via URL query
    // parameter (URL tokens leak through proxy/access logs).
    final wsUrl = AppConfig.wsBaseUrl;

    debugPrint('TelemetrySocket: connecting for machineId=$machineId');
    _client = StompClient(
      config: StompConfig(
        url: wsUrl,
        // Disable the library's internal reconnect: it reuses the frozen
        // connect headers (stale token) and bypasses our backoff.
        reconnectDelay: Duration.zero,
        stompConnectHeaders: {'Authorization': 'Bearer $token'},
        webSocketConnectHeaders: {'Authorization': 'Bearer $token'},
        // STOMP heartbeats — required to detect half-dead mobile TCP
        // connections where neither side sees a clean close.
        heartbeatOutgoing: const Duration(seconds: 10),
        heartbeatIncoming: const Duration(seconds: 10),
        onConnect: (frame) {
          if (_disposed) return;
          _backoff.reset();
          debugPrint('TelemetrySocket: connected, subscribing for $machineId');
          _lastFencingState = null;
          _lastIgnitionOn = null;
          _client?.subscribe(
            destination: AppConfig.wsTopicTelemetryMachine(machineId),
            callback: handleTelemetryFrame,
          );
          onSubscribed();
        },
        onDisconnect: (frame) {
          debugPrint('TelemetrySocket: disconnected (STOMP)');
          _retainDecision();
          _scheduleReconnect();
        },
        onStompError: (frame) {
          debugPrint('TelemetrySocket: STOMP error received');
          _retainDecision();
          _scheduleReconnect();
        },
        onWebSocketError: (error) {
          // SEC-08: Don't log error details — may contain connection info.
          debugPrint('TelemetrySocket: WebSocket error');
          _retainDecision();
          _scheduleReconnect();
        },
        onWebSocketDone: () {
          // Fired when the underlying socket closes — including the
          // heartbeat-timeout path in stomp_dart_client, which bypasses
          // onDisconnect entirely. Clear state so the UI falls back to
          // the REST snapshot instead of showing frozen telemetry.
          debugPrint('TelemetrySocket: WebSocket done — clearing stale state');
          _retainDecision();
          _scheduleReconnect();
        },
      ),
    );
    _client?.activate();
  }

  @visibleForTesting
  void onSubscribed() {
    // The first subscription must also close the REST/socket connect race: a
    // decision committed just before SUBSCRIBE would otherwise wait for the next frame.
    _ref.invalidate(machineTelemetryProvider(machineId));
  }

  void _retainDecision() {
    if (_disposed) return;
    final previous = state;
    state = previous?.machineStatus == null
        ? null
        : Telemetry(
            deviceId: previous!.deviceId,
            machineStatus: previous.machineStatus,
          );
  }

  @visibleForTesting
  void handleTelemetryFrame(StompFrame frame) {
    try {
      if (_disposed || frame.body == null) return;
      final json = jsonDecode(frame.body!) as Map<String, dynamic>;
      final frameMachineId = json['machineId'] as String?;
      if (frameMachineId != machineId) return;
      final incoming = Telemetry.fromJson(json);
      var prev = state;
      if (prev != null && prev.differentBinding(incoming)) {
        final unorderedBinding =
            incoming.machineStatus?.boundAt == null ||
            prev.machineStatus?.boundAt == null;
        if (!incoming.newerBindingThan(prev) && !unorderedBinding) return;
        // A frame without a status snapshot cannot be ordered by boundAt.
        // Adopt the topic's current device identity, discard prior measurements,
        // and reconcile once against the authorized REST snapshot.
        if (unorderedBinding) {
          _ref.invalidate(machineTelemetryProvider(machineId));
        }
        prev = null;
        _lastIgnitionOn = null;
        _lastFencingState = null;
      }
      final fencingState = json['fencingState'] as String?;
      final ignitionOn = json['ignitionOn'] as bool?;
      final fencingChanged =
          fencingState != null && fencingState != _lastFencingState;
      final ignitionChanged =
          ignitionOn != null && ignitionOn != _lastIgnitionOn;
      if (fencingChanged) _lastFencingState = fencingState;
      if (ignitionChanged) _lastIgnitionOn = ignitionOn;
      if (fencingChanged || ignitionChanged) {
        // Fetch the persisted, authorized snapshot only on state changes.
        // Repeated heartbeats and GPS-only frames must not trigger requests.
        // ACC is now a status source too, so an ignition transition also
        // refreshes the machine list the user returns to.
        _ref.invalidate(machineDetailProvider(machineId));
        _ref.invalidate(machineListProvider);
      }
      // Merge with existing state — GPS packets arrive with null for
      // battery/voltage/gsm/charging/ignition, so we keep the last known
      // values for fields that are null in the new frame.
      final statusOnly =
          incoming.machineStatus != null && incoming.timestamp == null;
      final observedAt = incoming.timestamp;
      bool acceptsObservation(Object? value, DateTime? previousAt) =>
          value != null &&
          observedAt != null &&
          (previousAt == null || observedAt.isAfter(previousAt));
      final acceptsAcc = acceptsObservation(
        incoming.ignitionOn,
        prev?.ignitionUpdatedAt,
      );
      final acceptsVoltage = acceptsObservation(
        incoming.voltage,
        prev?.voltageUpdatedAt,
      );
      final acceptsBattery = acceptsObservation(
        incoming.battery,
        prev?.batteryUpdatedAt,
      );
      final acceptsCharging = acceptsObservation(
        incoming.charging,
        prev?.chargingUpdatedAt,
      );
      final acceptsGsm = acceptsObservation(
        incoming.gsmSignal,
        prev?.gsmUpdatedAt,
      );
      state = Telemetry(
        machineStatus: prev == null
            ? incoming.machineStatus
            : prev.mergedStatus(incoming),
        id: incoming.id ?? prev?.id,
        deviceId: incoming.deviceId ?? prev?.deviceId,
        imei: incoming.imei ?? prev?.imei,
        voltage: acceptsVoltage ? incoming.voltage : prev?.voltage,
        voltageUpdatedAt: acceptsVoltage ? observedAt : prev?.voltageUpdatedAt,
        battery: acceptsBattery ? incoming.battery : prev?.battery,
        batteryUpdatedAt: acceptsBattery ? observedAt : prev?.batteryUpdatedAt,
        gsmSignal: acceptsGsm ? incoming.gsmSignal : prev?.gsmSignal,
        gsmUpdatedAt: acceptsGsm ? observedAt : prev?.gsmUpdatedAt,
        charging: acceptsCharging ? incoming.charging : prev?.charging,
        chargingUpdatedAt: acceptsCharging
            ? observedAt
            : prev?.chargingUpdatedAt,
        ignitionOn: acceptsAcc ? incoming.ignitionOn : prev?.ignitionOn,
        ignitionUpdatedAt: acceptsAcc ? observedAt : prev?.ignitionUpdatedAt,
        timestamp:
            observedAt != null &&
                (prev?.timestamp == null ||
                    observedAt.isAfter(prev!.timestamp!))
            ? observedAt
            : prev?.timestamp ?? observedAt,
        receivedAt: statusOnly ? prev?.receivedAt : DateTime.now(),
      );
      if (prev == null) {
        debugPrint('TelemetrySocket: first frame received for $machineId');
      }
    } catch (e) {
      // Never surface raw exceptions to the UI — log and swallow.
      // SEC-08: Don't log exception details — may contain telemetry data.
      debugPrint('TelemetrySocket: failed to handle telemetry frame');
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_backoff.next(), () {
      connect();
    });
  }

  void disconnect() {
    state = null;
    _backoff.reset();
    _reconnectTimer?.cancel();
    _client?.deactivate();
    _client = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _client?.deactivate();
    super.dispose();
  }
}

/// Latest telemetry pushed over the socket for a machine (null until a
/// frame arrives). Keeping this provider alive also keeps the underlying
/// WebSocket connected; widgets fall back to the REST snapshot while it
/// is still null.
final telemetrySocketProvider = StateNotifierProvider.autoDispose
    .family<TelemetrySocketController, Telemetry?, String>(
      (ref, machineId) => TelemetrySocketController(ref, machineId),
    );

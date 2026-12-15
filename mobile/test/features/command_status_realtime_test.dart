// Tests for real-time command status updates (Phase 5).
//
// Covers: CommandStatusUpdate parsing of the backend broadcast payload,
// Command.copyWith / terminal-state getters, and CommandNotifier.applyStatusUpdate
// matching rules.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:stomp_dart_client/stomp_frame.dart';

import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/features/commands/providers/command_socket_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/features/machines/providers/telemetry_socket_provider.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/command.dart';
import 'package:yantrago/models/command_status_update.dart';

Command _command({
  String id = 'c1',
  String machineId = 'm1',
  String status = 'SENT',
  String? lastError,
}) {
  return Command(
    id: id,
    machineId: machineId,
    deviceId: 'd1',
    imei: '000000000000001',
    commandType: 'ON',
    status: status,
    attemptCount: 1,
    maxAttempts: 3,
    lastError: lastError,
    createdAt: DateTime(2026, 1, 1),
  );
}

CommandStatusUpdate _update({
  String commandId = 'c1',
  String machineId = 'm1',
  String status = 'ACK',
  int attemptCount = 1,
  String? error,
}) {
  return CommandStatusUpdate(
    commandId: commandId,
    machineId: machineId,
    status: status,
    attemptCount: attemptCount,
    error: error,
  );
}

class _SeededNotifier extends CommandNotifier {
  _SeededNotifier(Command? c, {super.onCommandTerminal}) : super(Dio()) {
    if (c != null) seedLastCommand(c);
  }
}

/// Fast poll schedule for tests — milliseconds instead of seconds.
const fastBackoff = [Duration(milliseconds: 5)];
const fastSteady = Duration(milliseconds: 5);

Dio _dioWith(HttpClientAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = adapter;

/// In-memory backend for the command endpoints: the POST creates command
/// `c1` as SENT, and each status request answers with the next entry of
/// [statuses] (the last one repeats).
class _CommandAdapter implements HttpClientAdapter {
  _CommandAdapter(this.statuses);

  final List<String> statuses;
  int statusRequests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Map<String, Object> body;
    if (options.method == 'POST') {
      body = {
        'id': 'c1',
        'machineId': 'm1',
        'commandType': 'ON',
        'status': 'SENT',
        'attemptCount': 1,
        'createdAt': '2026-01-01T00:00:00Z',
      };
    } else {
      final index = statusRequests < statuses.length
          ? statusRequests
          : statuses.length - 1;
      statusRequests++;
      body = {'id': 'c1', 'status': statuses[index], 'attemptCount': 1};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'telemetry frames refresh list and detail only when reported state changes',
    () async {
      var detailReads = 0;
      var listReads = 0;
      final machine = Machine(
        id: 'm1',
        machineId: 'YG1',
        name: 'Fence',
        status: 'ACTIVE',
        isOnline: true,
        createdAt: DateTime(2026),
      );
      final container = ProviderContainer(
        overrides: [
          machineDetailProvider('m1').overrideWith((ref) async {
            detailReads++;
            return machine;
          }),
          machineListProvider.overrideWith((ref) async {
            listReads++;
            return [machine];
          }),
          telemetrySocketProvider('m1').overrideWith(
            (ref) => TelemetrySocketController(ref, 'm1', autoConnect: false),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(machineDetailProvider('m1'), (_, __) {});
      container.listen(machineListProvider, (_, __) {});
      container.listen(telemetrySocketProvider('m1'), (_, __) {});
      Future<void> settle() async {
        await container.read(machineDetailProvider('m1').future);
        await container.read(machineListProvider.future);
      }

      await settle();
      final socket = container.read(telemetrySocketProvider('m1').notifier);
      void frame(String body) => socket.handleTelemetryFrame(
        StompFrame(command: 'MESSAGE', headers: {}, body: body),
      );
      // A frame for another machine and GPS-only frames never refresh.
      frame('{"machineId":"other","fencingState":"ON"}');
      frame('{"machineId":"m1","voltage":12.0}');
      await settle();
      expect((detailReads, listReads), (1, 1));
      // The first ACC report is a state change (null → true): refresh once.
      frame('{"machineId":"m1","ignitionOn":true}');
      await settle();
      expect((detailReads, listReads), (2, 2));
      // Repeated same ACC value must not refresh again.
      frame('{"machineId":"m1","ignitionOn":true}');
      frame('{"machineId":"m1","voltage":12.0}');
      await settle();
      expect((detailReads, listReads), (2, 2));
      // An ACC transition refreshes again.
      frame('{"machineId":"m1","ignitionOn":false}');
      await settle();
      expect((detailReads, listReads), (3, 3));
      // Relay state changes still refresh, once per transition.
      frame('{"machineId":"m1","fencingState":"ON"}');
      await settle();
      expect((detailReads, listReads), (4, 4));
      frame('{"machineId":"m1","fencingState":"ON"}');
      frame('{"machineId":"m1","voltage":12.0}');
      await settle();
      expect((detailReads, listReads), (4, 4));
      frame('{"machineId":"m1","fencingState":"OFF"}');
      await settle();
      expect((detailReads, listReads), (5, 5));
    },
  );

  test('a DONE command frame refreshes machine detail and list', () async {
    var detailReads = 0;
    var listReads = 0;
    final machine = Machine(
      id: 'm1',
      machineId: 'YG1',
      name: 'Fence',
      status: 'ACTIVE',
      isOnline: true,
      createdAt: DateTime(2026),
    );
    final container = ProviderContainer(
      overrides: [
        machineDetailProvider('m1').overrideWith((ref) async {
          detailReads++;
          return machine;
        }),
        machineListProvider.overrideWith((ref) async {
          listReads++;
          return [machine];
        }),
        commandProvider.overrideWith(
          (ref) => _SeededNotifier(
            _command(),
            onCommandTerminal: (machineId, status) =>
                refreshAfterCommandTerminal(ref, machineId, status),
          ),
        ),
        commandSocketProvider('m1').overrideWith(
          (ref) => CommandSocketController(ref, 'm1', autoConnect: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(machineDetailProvider('m1'), (_, __) {});
    container.listen(machineListProvider, (_, __) {});
    container.listen(commandSocketProvider('m1'), (_, __) {});
    Future<void> settle() async {
      await container.read(machineDetailProvider('m1').future);
      await container.read(machineListProvider.future);
    }

    await settle();
    final socket = container.read(commandSocketProvider('m1').notifier);
    void frame(
      String status, {
      String machineId = 'm1',
    }) => socket.handleCommandStatusFrame(
      StompFrame(
        command: 'MESSAGE',
        headers: {},
        body: '{"commandId":"c1","machineId":"$machineId","status":"$status"}',
      ),
    );
    // An acknowledgement alone does not confirm the new state.
    frame('ACK');
    frame('DONE', machineId: 'other');
    await settle();
    expect((detailReads, listReads), (1, 1));
    frame('DONE');
    await settle();
    expect((detailReads, listReads), (2, 2));
    expect(container.read(commandProvider).lastCommand?.isDone, isTrue);
  });

  test(
    'a FAILED command frame does not refresh machine detail or list',
    () async {
      var detailReads = 0;
      var listReads = 0;
      final machine = Machine(
        id: 'm1',
        machineId: 'YG1',
        name: 'Fence',
        status: 'ACTIVE',
        isOnline: true,
        createdAt: DateTime(2026),
      );
      final container = ProviderContainer(
        overrides: [
          machineDetailProvider('m1').overrideWith((ref) async {
            detailReads++;
            return machine;
          }),
          machineListProvider.overrideWith((ref) async {
            listReads++;
            return [machine];
          }),
          commandProvider.overrideWith(
            (ref) => _SeededNotifier(
              _command(),
              onCommandTerminal: (machineId, status) =>
                  refreshAfterCommandTerminal(ref, machineId, status),
            ),
          ),
          commandSocketProvider('m1').overrideWith(
            (ref) => CommandSocketController(ref, 'm1', autoConnect: false),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(machineDetailProvider('m1'), (_, __) {});
      container.listen(machineListProvider, (_, __) {});
      container.listen(commandSocketProvider('m1'), (_, __) {});
      await container.read(machineDetailProvider('m1').future);
      await container.read(machineListProvider.future);

      final socket = container.read(commandSocketProvider('m1').notifier);
      socket.handleCommandStatusFrame(
        StompFrame(
          command: 'MESSAGE',
          headers: {},
          body: '{"commandId":"c1","machineId":"m1","status":"FAILED"}',
        ),
      );
      await container.read(machineDetailProvider('m1').future);
      await container.read(machineListProvider.future);

      // The machine state did not change, so no refetch — the funnel still
      // fired exactly once for history (nothing listens to it here).
      expect((detailReads, listReads), (1, 1));
      expect(container.read(commandProvider).lastCommand?.isFailed, isTrue);
    },
  );

  group('CommandNotifier status follow-up', () {
    const interval = Duration(milliseconds: 10);
    Future<void> wait() => Future<void>.delayed(interval * 12);

    test('confirms DONE over REST when no socket or push reports it', () async {
      final adapter = _CommandAdapter(['SENT', 'ACK', 'DONE']);
      final confirmed = <String>[];
      final notifier = CommandNotifier(
        _dioWith(adapter),
        onCommandTerminal: (machineId, status) {
          if (status == 'DONE') confirmed.add(machineId);
        },
        backoffSteps: fastBackoff,
        steadyPollDelay: fastSteady,
      );
      addTearDown(notifier.dispose);

      await notifier.sendCommand(
        machineId: 'm1',
        imei: '000000000000001',
        commandType: 'FENCING_ON',
      );
      expect(notifier.state.pending, isTrue);
      await wait();

      expect(notifier.state.lastCommand?.isDone, isTrue);
      expect(notifier.state.pending, isFalse);
      expect(confirmed, ['m1']);
      // Terminal — no further status requests.
      final requests = adapter.statusRequests;
      await wait();
      expect(adapter.statusRequests, requests);
    });

    test(
      'a failed command is recorded without confirming machine state',
      () async {
        final adapter = _CommandAdapter(['FAILED']);
        final confirmed = <String>[];
        final notifier = CommandNotifier(
          _dioWith(adapter),
          onCommandTerminal: (machineId, status) => confirmed.add(status),
          backoffSteps: fastBackoff,
          steadyPollDelay: fastSteady,
        );
        addTearDown(notifier.dispose);

        await notifier.sendCommand(
          machineId: 'm1',
          imei: '000000000000001',
          commandType: 'FENCING_OFF',
        );
        await wait();

        expect(notifier.state.lastCommand?.isFailed, isTrue);
        // The funnel fires once with the terminal status — the wiring
        // (not the notifier) decides FAILED does not refresh machine state.
        expect(confirmed, ['FAILED']);
      },
    );

    test(
      'stops once another channel has delivered the terminal status',
      () async {
        final adapter = _CommandAdapter(['SENT']);
        final notifier = CommandNotifier(
          _dioWith(adapter),
          backoffSteps: fastBackoff,
          steadyPollDelay: fastSteady,
        );
        addTearDown(notifier.dispose);

        await notifier.sendCommand(
          machineId: 'm1',
          imei: '000000000000001',
          commandType: 'FENCING_ON',
        );
        notifier.applyStatusUpdate(_update(status: 'DONE'));
        await wait();

        expect(adapter.statusRequests, 0);
      },
    );
  });

  group('CommandNotifier polling schedule (Phase 3)', () {
    test('growing backoff then steady cadence', () {
      final notifier = CommandNotifier(Dio(), jitter: () => 0.5);
      addTearDown(notifier.dispose);
      expect(notifier.pollDelayFor(0, 'm1'), const Duration(seconds: 2));
      expect(notifier.pollDelayFor(1, 'm1'), const Duration(seconds: 3));
      expect(notifier.pollDelayFor(2, 'm1'), const Duration(seconds: 5));
      expect(notifier.pollDelayFor(3, 'm1'), const Duration(seconds: 8));
      expect(notifier.pollDelayFor(4, 'm1'), const Duration(seconds: 10));
      expect(notifier.pollDelayFor(9, 'm1'), const Duration(seconds: 10));
    });

    test(
      'drops to a flat safety-net cadence while the live channel is connected',
      () {
        final notifier = CommandNotifier(
          Dio(),
          jitter: () => 0.5,
          isLiveChannelConnected: (_) => true,
        );
        addTearDown(notifier.dispose);
        for (var step = 0; step < 6; step++) {
          expect(
            notifier.pollDelayFor(step, 'm1'),
            const Duration(seconds: 10),
          );
        }
      },
    );

    test('jitter spreads each delay by up to ±20%', () {
      final low = CommandNotifier(Dio(), jitter: () => 0.0);
      final high = CommandNotifier(Dio(), jitter: () => 0.999);
      addTearDown(low.dispose);
      addTearDown(high.dispose);
      expect(low.pollDelayFor(4, 'm1').inMilliseconds, 8000);
      expect(high.pollDelayFor(4, 'm1').inMilliseconds, closeTo(11996, 1));
    });

    test('waits for Retry-After after a 429 before polling again', () async {
      final adapter = _RateLimitedAdapter();
      final notifier = CommandNotifier(
        _dioWith(adapter),
        backoffSteps: fastBackoff,
        steadyPollDelay: fastSteady,
        followWindow: const Duration(seconds: 4),
      );
      addTearDown(notifier.dispose);

      await notifier.sendCommand(
        machineId: 'm1',
        imei: '000000000000001',
        commandType: 'FENCING_ON',
      );
      await Future<void>.delayed(const Duration(seconds: 2, milliseconds: 500));

      expect(adapter.requestTimes.length, greaterThanOrEqualTo(2));
      final gap = adapter.requestTimes[1].difference(adapter.requestTimes[0]);
      expect(gap.inMilliseconds, greaterThanOrEqualTo(900));
    });

    test(
      'clears the busy state when the follow window ends without a terminal status',
      () async {
        final adapter = _CommandAdapter(['SENT']);
        final notifier = CommandNotifier(
          _dioWith(adapter),
          backoffSteps: fastBackoff,
          steadyPollDelay: fastSteady,
          followWindow: const Duration(milliseconds: 30),
        );
        addTearDown(notifier.dispose);

        await notifier.sendCommand(
          machineId: 'm1',
          imei: '000000000000001',
          commandType: 'FENCING_ON',
        );
        expect(notifier.state.pending, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(notifier.state.lastCommand?.isTerminal, isNot(true));
        expect(notifier.state.pending, isFalse);
        // Polling stops entirely once the window ends.
        final requests = adapter.statusRequests;
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(adapter.statusRequests, requests);
      },
    );

    test('stops polling when the notifier is disposed', () async {
      final adapter = _CommandAdapter(['SENT']);
      final notifier = CommandNotifier(
        _dioWith(adapter),
        backoffSteps: fastBackoff,
        steadyPollDelay: fastSteady,
      );

      await notifier.sendCommand(
        machineId: 'm1',
        imei: '000000000000001',
        commandType: 'FENCING_ON',
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final requests = adapter.statusRequests;
      expect(requests, greaterThan(0));
      notifier.dispose();
      // One request can legitimately be in flight at the moment of
      // disposal — but after settling nothing new may start.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final settled = adapter.statusRequests;
      expect(settled, lessThanOrEqualTo(requests + 1));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(adapter.statusRequests, settled);
    });

    test(
      'duplicate terminal updates fire the completion callback exactly once',
      () {
        final calls = <String>[];
        final notifier = _SeededNotifier(
          _command(status: 'ACK'),
          onCommandTerminal: (_, status) => calls.add(status),
        );
        addTearDown(notifier.dispose);

        notifier.applyStatusUpdate(_update(status: 'DONE'));
        notifier.applyStatusUpdate(_update(status: 'DONE'));
        notifier.applyStatusUpdate(_update(status: 'TIMEOUT'));

        expect(calls, ['DONE']);
      },
    );
  });

  group('CommandStatusUpdate.fromJson', () {
    test('parses the backend broadcast payload', () {
      final update = CommandStatusUpdate.fromJson({
        'commandId': 'c1',
        'machineId': 'm1',
        'status': 'ACK',
        'attemptCount': 2,
        'error': '',
        'timestamp': '2026-01-01T00:00:00',
      });
      expect(update.commandId, 'c1');
      expect(update.machineId, 'm1');
      expect(update.status, 'ACK');
      expect(update.attemptCount, 2);
      expect(
        update.error,
        isNull,
        reason: 'empty error string normalizes to null',
      );
    });

    test('keeps non-empty error text', () {
      final update = CommandStatusUpdate.fromJson({
        'commandId': 'c1',
        'machineId': 'm1',
        'status': 'FAILED',
        'attemptCount': 3,
        'error': 'Device not online',
      });
      expect(update.error, 'Device not online');
    });

    test('defaults attemptCount to 0 when missing', () {
      final update = CommandStatusUpdate.fromJson({
        'commandId': 'c1',
        'machineId': 'm1',
        'status': 'SENT',
      });
      expect(update.attemptCount, 0);
    });
  });

  group('Command model', () {
    test('copyWith preserves untouched fields', () {
      final original = _command(status: 'SENT');
      final copy = original.copyWith(status: 'ACK', attemptCount: 2);
      expect(copy.id, original.id);
      expect(copy.machineId, original.machineId);
      expect(copy.commandType, original.commandType);
      expect(copy.createdAt, original.createdAt);
      expect(copy.status, 'ACK');
      expect(copy.attemptCount, 2);
    });

    test('isTimeout / isTerminal', () {
      expect(_command(status: 'TIMEOUT').isTimeout, isTrue);
      expect(_command(status: 'TIMEOUT').isTerminal, isTrue);
      expect(_command(status: 'DONE').isTerminal, isTrue);
      expect(_command(status: 'FAILED').isTerminal, isTrue);
      expect(_command(status: 'SENT').isTerminal, isFalse);
      expect(_command(status: 'ACK').isTerminal, isFalse);
    });
  });

  group('CommandNotifier.applyStatusUpdate', () {
    test('SENT → ACK updates status and stays pending', () {
      final notifier = _SeededNotifier(_command(status: 'SENT'));
      notifier.applyStatusUpdate(_update(status: 'ACK', attemptCount: 1));
      expect(notifier.state.lastCommand?.status, 'ACK');
      expect(notifier.state.pending, isTrue);
    });

    test('→ DONE clears pending and sets completedAt', () {
      final notifier = _SeededNotifier(_command(status: 'ACK'));
      notifier.applyStatusUpdate(_update(status: 'DONE'));
      expect(notifier.state.lastCommand?.isDone, isTrue);
      expect(notifier.state.lastCommand?.completedAt, isNotNull);
      expect(notifier.state.pending, isFalse);
    });

    test('→ TIMEOUT marks timeout and carries error', () {
      final notifier = _SeededNotifier(_command(status: 'SENT'));
      notifier.applyStatusUpdate(
        _update(status: 'TIMEOUT', error: 'Device did not respond'),
      );
      expect(notifier.state.lastCommand?.isTimeout, isTrue);
      expect(notifier.state.lastCommand?.lastError, 'Device did not respond');
      expect(notifier.state.pending, isFalse);
    });

    test('ignores updates for a different commandId', () {
      final notifier = _SeededNotifier(_command(id: 'c1', status: 'SENT'));
      notifier.applyStatusUpdate(_update(commandId: 'other', status: 'DONE'));
      expect(notifier.state.lastCommand?.status, 'SENT');
      expect(notifier.state.pending, isTrue);
    });

    test('ignores updates when no command has been sent', () {
      final notifier = _SeededNotifier(null);
      notifier.applyStatusUpdate(_update(status: 'DONE'));
      expect(notifier.state.lastCommand, isNull);
      expect(notifier.state.pending, isFalse);
    });
  });

  group('CommandNotifier 409 handling (Phase 2)', () {
    test(
      '409 with COMMAND_IN_PROGRESS throws CommandInProgressException',
      () async {
        final notifier = CommandNotifier(_dioWith(_ConflictAdapter()));
        addTearDown(notifier.dispose);

        expect(
          notifier.sendCommand(
            machineId: 'm1',
            imei: '000000000000001',
            commandType: 'FENCING_ON',
          ),
          throwsA(isA<CommandInProgressException>()),
        );
      },
    );

    test('other failures still throw the original DioException', () async {
      final notifier = CommandNotifier(_dioWith(_ServerErrorAdapter()));
      addTearDown(notifier.dispose);

      expect(
        notifier.sendCommand(
          machineId: 'm1',
          imei: '000000000000001',
          commandType: 'FENCING_ON',
        ),
        throwsA(isA<DioException>()),
      );
    });
  });
}

/// Adapter answering every POST with 409 COMMAND_IN_PROGRESS — the backend's
/// refusal when the machine already has an open command.
class _ConflictAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'status': 409,
        'error': 'Conflict',
        'code': 'COMMAND_IN_PROGRESS',
        'message': 'A command is already in progress for machine: m1',
      }),
      409,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Adapter answering every POST with a plain 500 — must not be retyped.
class _ServerErrorAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({'status': 500, 'error': 'Internal Server Error'}),
      500,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Adapter answering the first status GET with 429 + Retry-After: 1 and
/// subsequent GETs with SENT — records the time of every status request.
class _RateLimitedAdapter implements HttpClientAdapter {
  final List<DateTime> requestTimes = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.method == 'POST') {
      return ResponseBody.fromString(
        jsonEncode({
          'id': 'c1',
          'machineId': 'm1',
          'commandType': 'ON',
          'status': 'SENT',
          'attemptCount': 1,
          'createdAt': '2026-01-01T00:00:00Z',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    requestTimes.add(DateTime.now());
    if (requestTimes.length == 1) {
      return ResponseBody.fromString(
        jsonEncode({'status': 429, 'error': 'Too Many Requests'}),
        429,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          'retry-after': ['1'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'id': 'c1', 'status': 'SENT', 'attemptCount': 1}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

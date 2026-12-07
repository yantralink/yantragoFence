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
  _SeededNotifier(Command? c) : super(Dio()) {
    if (c != null) seedLastCommand(c);
  }
}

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
    'relay frames refresh list and detail only when reported state changes',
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
      frame('{"machineId":"other","fencingState":"ON"}');
      frame('{"machineId":"m1","ignitionOn":true}');
      await settle();
      expect((detailReads, listReads), (1, 1));
      frame('{"machineId":"m1","fencingState":"ON"}');
      await settle();
      expect((detailReads, listReads), (2, 2));
      frame('{"machineId":"m1","fencingState":"ON"}');
      frame('{"machineId":"m1","voltage":12.0}');
      await settle();
      expect((detailReads, listReads), (2, 2));
      frame('{"machineId":"m1","fencingState":"OFF"}');
      await settle();
      expect((detailReads, listReads), (3, 3));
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
        commandProvider.overrideWith((ref) => _SeededNotifier(_command())),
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

  group('CommandNotifier status follow-up', () {
    const interval = Duration(milliseconds: 10);
    Future<void> wait() => Future<void>.delayed(interval * 12);

    test('confirms DONE over REST when no socket or push reports it', () async {
      final adapter = _CommandAdapter(['SENT', 'ACK', 'DONE']);
      final confirmed = <String>[];
      final notifier = CommandNotifier(
        _dioWith(adapter),
        onMachineStateConfirmed: confirmed.add,
        statusPollInterval: interval,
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
          onMachineStateConfirmed: confirmed.add,
          statusPollInterval: interval,
        );
        addTearDown(notifier.dispose);

        await notifier.sendCommand(
          machineId: 'm1',
          imei: '000000000000001',
          commandType: 'FENCING_OFF',
        );
        await wait();

        expect(notifier.state.lastCommand?.isFailed, isTrue);
        expect(confirmed, isEmpty);
      },
    );

    test(
      'stops once another channel has delivered the terminal status',
      () async {
        final adapter = _CommandAdapter(['SENT']);
        final notifier = CommandNotifier(
          _dioWith(adapter),
          statusPollInterval: interval,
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
        final notifier = CommandNotifier(
          _dioWith(_ConflictAdapter()),
          statusPollInterval: const Duration(milliseconds: 10),
        );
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
      final notifier = CommandNotifier(
        _dioWith(_ServerErrorAdapter()),
        statusPollInterval: const Duration(milliseconds: 10),
      );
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

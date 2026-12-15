// Provider-level tests for tenant-wide and machine-specific command history.
// Dio is replaced by an in-memory adapter, so no network is contacted.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/network/api_client.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/commands/providers/command_provider.dart';
import 'package:yantrago/models/user.dart';

const User _user = User(
  id: 'u1',
  email: 'demo@example.invalid',
  fullName: 'Demo User',
  role: 'CUSTOMER',
  active: true,
  organizationName: 'Demo Farm',
);

Map<String, dynamic> _commandJson(String id, String machineId) => {
  'id': id,
  'machineId': machineId,
  'commandType': 'ON',
  'status': 'DONE',
  'attemptCount': 1,
  'createdAt': '2026-01-01T00:00:00Z',
};

class _CommandHistoryAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> queries = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = Map<String, dynamic>.from(options.queryParameters);
    queries.add(query);
    final page = (query['page'] as num?)?.toInt() ?? 0;
    final machineId = query['machineId'] as String? ?? 'all-machines';
    final body = {
      'content': [_commandJson('command-page-$page', machineId)],
      'number': page,
      'totalPages': 2,
    };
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

ProviderContainer _containerFor(_CommandHistoryAdapter adapter) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  final container = ProviderContainer(
    overrides: [
      apiClientProvider.overrideWithValue(dio),
      currentUserProvider.overrideWith((ref) => _user),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<CommandHistoryState> _waitForState(
  ProviderContainer container,
  ProviderListenable<AsyncValue<CommandHistoryState>> provider,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    final value = container.read(provider).valueOrNull;
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Command history did not load: ${container.read(provider)}');
}

void main() {
  test('tenant-wide history does not send a machineId filter', () async {
    final adapter = _CommandHistoryAdapter();
    final container = _containerFor(adapter);
    final subscription = container.listen(commandHistoryProvider, (_, __) {});
    addTearDown(subscription.close);

    final state = await _waitForState(container, commandHistoryProvider);

    expect(state.commands, hasLength(1));
    expect(state.commands.single.id, 'command-page-0');
    expect(adapter.queries, hasLength(1));
    expect(adapter.queries.single['page'], 0);
    expect(adapter.queries.single['size'], 20);
    expect(adapter.queries.single.containsKey('machineId'), isFalse);
  });

  test('machine history sends the machineId filter', () async {
    final adapter = _CommandHistoryAdapter();
    final container = _containerFor(adapter);
    final provider = machineCommandHistoryProvider('machine-1');
    final subscription = container.listen(provider, (_, __) {});
    addTearDown(subscription.close);

    final state = await _waitForState(container, provider);

    expect(state.commands, hasLength(1));
    expect(state.commands.single.machineId, 'machine-1');
    expect(adapter.queries, hasLength(1));
    expect(adapter.queries.single['machineId'], 'machine-1');
    expect(adapter.queries.single['page'], 0);
  });

  test('machine history keeps the filter while loading more pages', () async {
    final adapter = _CommandHistoryAdapter();
    final container = _containerFor(adapter);
    final provider = machineCommandHistoryProvider('machine-1');
    final subscription = container.listen(provider, (_, __) {});
    addTearDown(subscription.close);

    final firstPage = await _waitForState(container, provider);
    expect(firstPage.hasMore, isTrue);

    await container.read(provider.notifier).loadMore();
    final state = container.read(provider).valueOrNull;

    expect(state?.commands.map((c) => c.id), [
      'command-page-0',
      'command-page-1',
    ]);
    expect(adapter.queries, hasLength(2));
    expect(adapter.queries[0]['machineId'], 'machine-1');
    expect(adapter.queries[1]['machineId'], 'machine-1');
    expect(adapter.queries[1]['page'], 1);
    expect(state?.hasMore, isFalse);
  });
}

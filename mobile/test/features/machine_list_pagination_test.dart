// Provider-level tests for machine list pagination.
//
// The backend returns a Spring Page; the provider must fetch every page
// so the fleet list and summary counts are complete. Dio is replaced by
// an in-memory adapter, so no network is contacted.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/core/network/api_client.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/machines/providers/machine_provider.dart';
import 'package:yantrago/models/machine.dart';
import 'package:yantrago/models/user.dart';

const User _user = User(
  id: 'u1',
  email: 'demo@example.invalid',
  fullName: 'Demo User',
  role: 'CUSTOMER',
  active: true,
  organizationName: 'Demo Farm',
);

Map<String, dynamic> _machineJson(int n) => {
  'id': 'machine-$n',
  'machineId': 'YG${n.toString().padLeft(6, '0')}',
  'name': 'Machine $n',
  'status': 'ACTIVE',
  'isOnline': true,
  'createdAt': '2026-01-01T00:00:00Z',
  'fencingState': n.isEven ? 'ON' : 'OFF',
};

Map<String, dynamic> _page(
  List<Map<String, dynamic>> content, {
  required int totalElements,
  required int totalPages,
  required bool last,
}) => {
  'content': content,
  'totalElements': totalElements,
  'totalPages': totalPages,
  'last': last,
};

/// Configurable in-memory backend for /api/v1/machines.
class _PagingAdapter implements HttpClientAdapter {
  _PagingAdapter({this.plainList = false, this.truncateAtPage});

  /// When true, respond with a plain JSON list instead of a Spring Page.
  final bool plainList;

  /// When set, respond with an empty content list from this page on
  /// (simulates a backend that shrinks mid-pagination).
  final int? truncateAtPage;

  final List<int> requestedPages = [];

  int get requests => requestedPages.length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final page = (options.queryParameters['page'] as num?)?.toInt() ?? 0;
    requestedPages.add(page);
    final Object body;
    if (plainList) {
      body = List.generate(3, _machineJson);
    } else {
      final truncated = truncateAtPage != null && page >= truncateAtPage!;
      final start = page * 100;
      final count = truncated ? 0 : (page < 2 ? 100 : 15);
      body = _page(
        List.generate(count, (i) => _machineJson(start + i)),
        totalElements: 215,
        totalPages: 3,
        last: page == 2,
      );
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

ProviderContainer _containerFor(_PagingAdapter adapter) {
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

void main() {
  test('fetches every page until the last one', () async {
    final adapter = _PagingAdapter();
    final list = await _containerFor(adapter).read(machineListProvider.future);
    expect(list, hasLength(215));
    expect(adapter.requests, 3);
    expect(adapter.requestedPages, [0, 1, 2]);
    // Stable IDs — no duplicates across pages.
    final ids = list.map((Machine m) => m.id).toSet();
    expect(ids, hasLength(215));
    // First page entries keep their real fields.
    expect(list.first.machineId, 'YG000000');
    expect(list.first.name, 'Machine 0');
  });

  test('stops after the first request for a plain-list response', () async {
    final adapter = _PagingAdapter(plainList: true);
    final list = await _containerFor(adapter).read(machineListProvider.future);
    expect(list, hasLength(3));
    expect(adapter.requests, 1);
  });

  test('stops when a page comes back empty', () async {
    // 215 machines reported, but page 1 is empty: never loop forever.
    final adapter = _PagingAdapter(truncateAtPage: 1);
    final list = await _containerFor(adapter).read(machineListProvider.future);
    expect(list, hasLength(100));
    expect(adapter.requests, 2);
  });
}

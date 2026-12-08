// Regression tests for machineScheduleProvider's empty-response handling.
//
// Production bug: for machines with no schedule yet the backend returns
// 204 No Content. Dio decodes that empty body as an empty STRING (''),
// which is neither null nor a Map — the provider's guard missed it, the
// cast threw, and the schedule card collapsed into a permanent error
// retry row. First-time users could never see the schedule setup CTA.

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yantrago/core/network/api_client.dart';
import 'package:yantrago/features/auth/providers/auth_provider.dart';
import 'package:yantrago/features/schedules/providers/schedule_provider.dart';
import 'package:yantrago/models/user.dart';

const _user = User(
  id: 'u1',
  organizationId: 'o1',
  email: 'a@example.invalid',
  fullName: 'Customer',
  role: 'CUSTOMER',
  active: true,
);

Dio _dioResponding({required int statusCode, Object? data}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: statusCode,
            // Faithful to real transport: Dio's sync transformer decodes an
            // empty 204 body without a JSON content-type as '' — not null.
            data: data,
          ),
        );
      },
    ),
  );
  return dio;
}

void main() {
  group('machineScheduleProvider', () {
    test(
      '204 empty body (empty string) means no schedule — null, not error',
      () async {
        final container = ProviderContainer(
          overrides: [
            currentUserProvider.overrideWith((ref) => _user),
            apiClientProvider.overrideWithValue(
              _dioResponding(statusCode: 204, data: ''),
            ),
          ],
        );
        addTearDown(container.dispose);

        final result = await container.read(
          machineScheduleProvider('m1').future,
        );
        expect(result, isNull);
      },
    );

    test('null body means no schedule — null, not error', () async {
      final container = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith((ref) => _user),
          apiClientProvider.overrideWithValue(_dioResponding(statusCode: 204)),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(machineScheduleProvider('m1').future);
      expect(result, isNull);
    });

    test('a configured schedule parses normally', () async {
      final container = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith((ref) => _user),
          apiClientProvider.overrideWithValue(
            _dioResponding(
              statusCode: 200,
              data: {
                'id': 's1',
                'machineId': 'm1',
                'onTime': '18:00:00',
                'offTime': '07:00:00',
                'daysOfWeek': 127,
                'timezone': 'Asia/Kolkata',
                'enabled': true,
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final result = await container.read(machineScheduleProvider('m1').future);
      expect(result, isNotNull);
      expect(result!.enabled, isTrue);
    });
  });
}

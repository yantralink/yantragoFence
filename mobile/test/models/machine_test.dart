import 'package:flutter_test/flutter_test.dart';
import 'package:yantrago/models/machine.dart';

void main() {
  group('Machine.fromJson', () {
    test('parses backend date-only SIM expiry as a local calendar date', () {
      final machine = Machine.fromJson(<String, dynamic>{
        'id': 'machine-uuid',
        'machineId': 'YG000009',
        'name': 'Accenture Machine 2',
        'status': 'ACTIVE',
        'isOnline': true,
        'createdAt': '2026-12-08T10:00:00Z',
        'simExpiryDate': '2027-12-08',
      });

      expect(machine.simExpiryDate, DateTime(2027, 12, 8));
      expect(machine.simExpiryDate!.isUtc, isFalse);
    });

    test('keeps SIM expiry null when backend has not initialized it', () {
      final machine = Machine.fromJson(<String, dynamic>{
        'id': 'machine-uuid',
        'machineId': 'YG000009',
        'name': 'Accenture Machine 2',
        'status': 'ACTIVE',
        'isOnline': true,
        'createdAt': '2026-12-08T10:00:00Z',
        'simExpiryDate': null,
      });

      expect(machine.simExpiryDate, isNull);
    });
  });
}

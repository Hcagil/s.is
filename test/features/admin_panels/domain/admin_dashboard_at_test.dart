import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_dashboard.dart';

void main() {
  group('AdminDashboard.at', () {
    test('int value', () {
      final dashboard = AdminDashboard.fromFields({'at': 1700000000});
      expect(dashboard.at, 1700000000);
    });

    test('double value', () {
      final dashboard = AdminDashboard.fromFields({'at': 1700000000.0});
      expect(dashboard.at, 1700000000);
      expect(dashboard.at, isA<int>());
    });

    test('missing key', () {
      final dashboard = AdminDashboard.fromFields({});
      expect(dashboard.at, isNull);
    });

    test('string value', () {
      final dashboard = AdminDashboard.fromFields({'at': '1700000000'});
      expect(dashboard.at, isNull);
    });

    test('null value', () {
      final dashboard = AdminDashboard.fromFields({'at': null});
      expect(dashboard.at, isNull);
    });
  });
}

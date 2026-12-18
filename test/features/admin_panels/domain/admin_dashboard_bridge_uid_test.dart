import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_dashboard.dart';

void main() {
  test('valid lowercase UUID is returned', () {
    final dashboard = AdminDashboard.fromFields({
      'bridge_uid': '11111111-2222-4333-8444-555555555555',
    });
    expect(dashboard.bridgeUid, '11111111-2222-4333-8444-555555555555');
  });

  test('absent bridge_uid field returns null', () {
    final dashboard = AdminDashboard.fromFields({});
    expect(dashboard.bridgeUid, isNull);
  });

  test('null bridge_uid value returns null', () {
    final dashboard = AdminDashboard.fromFields({'bridge_uid': null});
    expect(dashboard.bridgeUid, isNull);
  });

  test('uppercase UUID returns null', () {
    final dashboard = AdminDashboard.fromFields({
      'bridge_uid': 'AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE',
    });
    expect(dashboard.bridgeUid, isNull);
  });

  test('non-UUID string returns null', () {
    final dashboard = AdminDashboard.fromFields({'bridge_uid': 'bridge'});
    expect(dashboard.bridgeUid, isNull);
  });

  test('empty string returns null', () {
    final dashboard = AdminDashboard.fromFields({'bridge_uid': ''});
    expect(dashboard.bridgeUid, isNull);
  });

  test('integer value returns null', () {
    final dashboard = AdminDashboard.fromFields({'bridge_uid': 5});
    expect(dashboard.bridgeUid, isNull);
  });

  test('UUID with trailing space returns null', () {
    final dashboard = AdminDashboard.fromFields({
      'bridge_uid': '11111111-2222-4333-8444-555555555555 ',
    });
    expect(dashboard.bridgeUid, isNull);
  });

  test('UUID with invalid last character returns null', () {
    final dashboard = AdminDashboard.fromFields({
      'bridge_uid': '11111111-2222-4333-8444-55555555555x',
    });
    expect(dashboard.bridgeUid, isNull);
  });

  test('different key name returns null', () {
    final dashboard = AdminDashboard.fromFields({
      'bridgeUid': '11111111-2222-4333-8444-555555555555',
    });
    expect(dashboard.bridgeUid, isNull);
  });

  test('uid key returns null', () {
    final dashboard = AdminDashboard.fromFields({
      'uid': '11111111-2222-4333-8444-555555555555',
    });
    expect(dashboard.bridgeUid, isNull);
  });

  test('valid bridge_uid and at field', () {
    final dashboard = AdminDashboard.fromFields({
      'bridge_uid': '11111111-2222-4333-8444-555555555555',
      'at': 1700000000,
    });
    expect(dashboard.bridgeUid, '11111111-2222-4333-8444-555555555555');
    expect(dashboard.at, 1700000000);
  });
}

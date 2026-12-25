import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/notifications/data/local_push_display.dart';
import 'package:sis/features/notifications/data/push_receipt_log.dart';

import '../../support/push_platform.dart';

const _prefsChannel = MethodChannel('plugins.flutter.io/shared_preferences');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Shade shade;
  late DiskPrefs disk;
  void newIsolate() => SharedPreferences.resetStatic();
  Future<List<Map<String, Object?>>> receipts() async {
    newIsolate();
    return PushReceiptLog.pending();
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    shade = Shade();
    disk = DiskPrefs();
    messenger.setMockMethodCallHandler(Shade.channel, shade.handle);
    messenger.setMockMethodCallHandler(_prefsChannel, disk.handle);
    newIsolate();
    await LocalPushDisplay.init();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(Shade.channel, null);
    messenger.setMockMethodCallHandler(_prefsChannel, null);
  });

  test('1. note admin:1:5', () async {
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] = '1700000000123,high,normal,n,peek=not_pinned';
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.length, 1);
    final receipt = r.first;
    expect(receipt['stage'], 'error');
    expect(
      receipt['error'],
      'admin_note native=1700000000123 prio=high/normal fast=native peek=not_pinned',
    );
    expect(receipt.containsKey('message_id'), false);
    expect(disk.values.containsKey(key), false);
  });

  test('2. call addAdminReasons twice', () async {
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] = '1700000000123,high,normal,n,peek=not_pinned';
    await PushReceiptLog.addAdminReasons();
    newIsolate();
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.length, 1);
  });

  test('3. two coded notes', () async {
    disk.values['flutter.sis.push_arrival.admin:1:5'] =
        '1700000000123,high,normal,n,peek=not_pinned';
    disk.values['flutter.sis.push_arrival.admin:2:6'] =
        '1700000000456,low,high,n,peek=other';
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.length, 2);
  });

  test('4. code other:IllegalStateException', () async {
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] =
        '1700000000123,high,normal,n,peek=other:IllegalStateException';
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.length, 1);
    expect(
      r.first['error'],
      'admin_note native=1700000000123 prio=high/normal fast=native peek=other:IllegalStateException',
    );
  });

  test('5. notes with n and q', () async {
    disk.values['flutter.sis.push_arrival.admin:1:5'] =
        '1700000000123,high,high,n';
    disk.values['flutter.sis.push_arrival.admin:1:6'] =
        '1700000000123,high,high,q';
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.isEmpty, true);
    expect(
      disk.values['flutter.sis.push_arrival.admin:1:5'],
      '1700000000123,high,high,n',
    );
    expect(
      disk.values['flutter.sis.push_arrival.admin:1:6'],
      '1700000000123,high,high,q',
    );
  });

  test('6. ordinary chat note', () async {
    final key = 'flutter.sis.push_arrival.6f1b7c1e-2a55-4c1f-9e0a-0d7f7b1a2c3d';
    disk.values[key] = '1700000000123,high,high,n';
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.isEmpty, true);
    expect(disk.values[key], '1700000000123,high,high,n');
  });

  test('7. junk values', () async {
    disk.values['flutter.sis.push_arrival.admin:1:5'] = 'garbage';
    disk.values['flutter.sis.push_arrival.admin:1:6'] = '';
    disk.values['flutter.sis.push_arrival.admin:1:7'] = 12345;
    await expectLater(PushReceiptLog.addAdminReasons(), completes);
  });

  test('8. unreadable preferences', () async {
    messenger.setMockMethodCallHandler(
      _prefsChannel,
      (MethodCall c) async => throw PlatformException(code: 'io'),
    );
    newIsolate();
    await expectLater(PushReceiptLog.addAdminReasons(), completes);
  });

  test('9. forUser changes member', () async {
    await LocalPushDisplay.forUser('member-a');
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] = '1700000000123,high,normal,n,peek=not_pinned';
    newIsolate();
    await LocalPushDisplay.forUser('member-b');
    expect(disk.values.containsKey(key), false);
    final r = await receipts();
    expect(r.isEmpty, true);
  });

  test('10. forUser(null)', () async {
    await LocalPushDisplay.forUser('member-a');
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] = '1700000000123,high,normal,n,peek=not_pinned';
    newIsolate();
    await LocalPushDisplay.forUser(null);
    expect(disk.values.containsKey(key), false);
    final r = await receipts();
    expect(r.isEmpty, true);
  });

  test('11. same member keeps note', () async {
    await LocalPushDisplay.forUser('member-a');
    final key = 'flutter.sis.push_arrival.admin:1:5';
    disk.values[key] = '1700000000123,high,normal,n,peek=not_pinned';
    newIsolate();
    await LocalPushDisplay.forUser('member-a');
    expect(disk.values.containsKey(key), true);
    await PushReceiptLog.addAdminReasons();
    final r = await receipts();
    expect(r.length, 1);
  });
}

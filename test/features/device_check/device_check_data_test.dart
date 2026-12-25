// test/features/device_check/device_check_data_test.dart

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/device_check/data/phone_device_tries.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';

import '../../support/device_check_fakes.dart';

// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

import '../../support/secure_channel_fake.dart';

const storage = FlutterSecureStorage();

String aged(String value, Duration age) {
  final parts = value.split('|');
  final n = int.tryParse(parts[1]);
  final t = DateTime.now().subtract(age);
  if (n != null) {
    parts[1] =
        (n > 100000000000000
                ? t.microsecondsSinceEpoch
                : n > 100000000000
                ? t.millisecondsSinceEpoch
                : t.millisecondsSinceEpoch ~/ 1000)
            .toString();
  } else {
    parts[1] = (DateTime.parse(parts[1]).isUtc ? t.toUtc() : t)
        .toIso8601String();
  }
  return parts.join('|');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DriveGooglePlatform google;
  late DevicePhone phone;
  late FakeDrive drive;
  late SupabaseClient client;
  late PhoneDeviceTries tries;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterSecureStorage.setMockInitialValues({'other.app.key': 'keep me'});
    google = DriveGooglePlatform();
    GoogleSignInPlatform.instance = google;
    phone = DevicePhone()..install();
    drive = FakeDrive();
    client = SupabaseClient(
      'http://supabase.test',
      'k',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    tries = PhoneDeviceTries(client, ensureGoogle: () async {});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    client.dispose();
  });

  test('A clean up deletes only the test items', () async {
    google.granted = true;
    drive.add('holiday.txt', 'mine');
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    await http.runWithClient(
      () => tries.write(TestItem.drive),
      () => drive.client,
    );
    expect(drive.names, containsAll(['holiday.txt', 'sis-device-check.txt']));
    final r = await http.runWithClient(
      () => tries.cleanUp(),
      () => drive.client,
    );
    expect(r.state, TryState.works);
    expect(await storage.read(key: 'sis.devicecheck.kept'), isNull);
    expect(await storage.read(key: 'other.app.key'), 'keep me');
    expect(phone.block, isNull);
    expect(drive.names, equals(['holiday.txt']));
  });

  test('B clean up with Drive never allowed is no fault', () async {
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    final r = await http.runWithClient(
      () => tries.cleanUp(),
      () => drive.client,
    );
    expect(r.state, TryState.works);
    expect(r.reason, isNot(contains('Drive')));
    expect(google.prompts, 0);
    expect(drive.requests, isEmpty);
  });

  test('C clean up names Drive when Drive fails', () async {
    google.granted = true;
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    drive.failWith = 500;
    final r = await http.runWithClient(
      () => tries.cleanUp(),
      () => drive.client,
    );
    expect(r.state, TryState.doesNot);
    expect(r.reason, contains('Drive'));
    expect(await storage.read(key: 'sis.devicecheck.kept'), isNull);
    expect(r.reason.toLowerCase(), isNot(contains('kept')));
  });

  test('D clean up names every place that failed', () async {
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    final secure = SecureChannelFake()..install();
    google.granted = true;
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    secure.failDelete = (group, key) => key == 'sis.devicecheck.kept';
    drive.failWith = 500;
    final r = await http.runWithClient(
      () => tries.cleanUp(),
      () => drive.client,
    );
    expect(r.state, TryState.doesNot);
    expect(r.reason, startsWith('Not cleared:'));
    expect(r.reason, contains('Drive'));
    expect(r.reason.toLowerCase(), contains('kept'));
    expect(secure.calls.where((c) => c.method == 'deleteAll'), isEmpty);
  });

  test('F no Google question before askDrive', () async {
    await http.runWithClient(() => tries.removeOld(), () => drive.client);
    await http.runWithClient(
      () => tries.write(TestItem.drive),
      () => drive.client,
    );
    await http.runWithClient(
      () => tries.read(TestItem.drive),
      () => drive.client,
    );
    await http.runWithClient(
      () => tries.delete(TestItem.drive),
      () => drive.client,
    );
    await http.runWithClient(() => tries.listDrive(), () => drive.client);
    await http.runWithClient(() => tries.cleanUp(), () => drive.client);
    expect(google.prompts, 0);
    await http.runWithClient(() => tries.askDrive(), () => drive.client);
    expect(google.prompts, 1);
  });

  test('G a no to Google gives its sentence', () async {
    google.refuses = true;
    final r = await http.runWithClient(
      () => tries.askDrive(),
      () => drive.client,
    );
    expect(r.state, isNot(TryState.works));
    expect(
      r.reason,
      startsWith('You said no, or closed the question. Nothing was allowed.'),
    );
  });

  test('H seven days', () async {
    google.granted = true;
    // Write kept
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    final keptVal = (await storage.read(key: 'sis.devicecheck.kept'))!;
    // Write drive
    await http.runWithClient(
      () => tries.write(TestItem.drive),
      () => drive.client,
    );
    final driveId = drive.files.entries
        .firstWhere((e) => e.value.name == 'sis-device-check.txt')
        .key;
    final driveVal = drive.files[driveId]!.content;

    // Age by 6 days 23h 59m 30s
    final age = const Duration(days: 7) - const Duration(seconds: 30);
    await storage.write(key: 'sis.devicecheck.kept', value: aged(keptVal, age));
    drive.files[driveId] = (
      name: 'sis-device-check.txt',
      content: aged(driveVal, age),
    );

    await http.runWithClient(() => tries.removeOld(), () => drive.client);
    expect(await storage.read(key: 'sis.devicecheck.kept'), isNotNull);
    expect(drive.files[driveId]!.content, isNotNull);

    // Age by 7 days 0h 0m 1s
    final age2 = const Duration(days: 7, seconds: 1);
    await storage.write(
      key: 'sis.devicecheck.kept',
      value: aged(keptVal, age2),
    );
    drive.files[driveId] = (
      name: 'sis-device-check.txt',
      content: aged(driveVal, age2),
    );

    await http.runWithClient(() => tries.removeOld(), () => drive.client);
    expect(await storage.read(key: 'sis.devicecheck.kept'), isNull);
    expect(drive.files[driveId], isNull);
  });

  test('I an old value that is not a test value stays', () async {
    google.granted = true;
    // Write a test value to get a timestamp
    await http.runWithClient(
      () => tries.write(TestItem.kept),
      () => drive.client,
    );
    final testVal = (await storage.read(key: 'sis.devicecheck.kept'))!;
    final timestamp = testVal.split('|')[1];

    // Create non-test value
    final nonTest = 'REAL|$timestamp|${testVal.split('|')[2]}';
    final agedNonTest = aged(nonTest, const Duration(days: 30));

    // Store in all places
    await storage.write(key: 'sis.devicecheck.kept', value: agedNonTest);
    final driveId = drive.add('sis-device-check.txt', agedNonTest);

    await http.runWithClient(() => tries.removeOld(), () => drive.client);

    final keptVal = await storage.read(key: 'sis.devicecheck.kept');
    expect(keptVal, agedNonTest);
    expect(drive.files[driveId]!.content, agedNonTest);
  });
}

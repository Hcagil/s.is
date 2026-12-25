// test/features/device_check/device_check_copy_phone_test.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:sis/features/device_check/data/phone_device_tries.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import '../../support/device_check_fakes.dart';

const userId = 'acc-7f3a9c1e-user-id';
const leak = 'ali@mail.test ${DriveGooglePlatform.token} $userId';
const secrets = [
  DriveGooglePlatform.token,
  'ali@mail.test',
  '1100220033',
  userId,
];

Future<String> everyButton(
  DeviceTries tries,
  http.Client web, {
  bool readOnly = false,
}) async {
  final c = ProviderContainer.test(
    overrides: [deviceTriesProvider.overrideWithValue(tries)],
  );
  c.listen(deviceCheckProvider, (_, _) {});
  final ctl = c.read(deviceCheckProvider.notifier);
  await http.runWithClient(() => ctl.open(), () => web);
  var n = 0;
  Future<void> press(
    Future<TryResult> Function(DeviceTries, bool Function()) a,
  ) => http.runWithClient(() => ctl.run('r${n++}', a), () => web);
  for (final i in TestItem.values) {
    if (!readOnly) await press((t, _) => t.write(i));
    await press((t, _) => t.read(i));
    if (!readOnly) await press((t, _) => t.delete(i));
  }
  await press((t, s) => t.speed(5, s));
  await press((t, _) => t.askDrive());
  await press((t, _) => t.listDrive());
  await press((t, _) => t.blockStoreStatus());
  if (!readOnly) await press((t, _) => t.cleanUp());
  final s = c.read(deviceCheckProvider);
  return [s.facts, ...s.results.values.map((r) => r.reason)].join('\n');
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

  test('a phone error text holds no secret', () async {
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    for (final name in [
      'sis/block_store',
      'plugins.it_nomads.com/flutter_secure_storage',
    ]) {
      final ch = MethodChannel(name);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            ch,
            (call) async =>
                throw PlatformException(code: 'boom', message: leak),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, null),
      );
    }
    google.granted = true;
    final text = await everyButton(tries, drive.client);
    for (final s in secrets) {
      expect(text, isNot(contains(s)), reason: text);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('stored test bytes are never copied', () async {
    FlutterSecureStorage.setMockInitialValues({});
    google.granted = true;
    await http.runWithClient(() async {
      for (final i in [TestItem.kept, TestItem.drive]) {
        final r = await tries.write(i);
        expect(r.state, TryState.works, reason: '$i ${r.reason}');
      }
    }, () => drive.client);
    final stored = [
      (await const FlutterSecureStorage().read(key: 'sis.devicecheck.kept'))!,
      drive.files.values.first.content,
    ];
    final text = await everyButton(tries, drive.client, readOnly: true);
    for (final v in stored) {
      final part = v.split('|')[2];
      for (var i = 0; i + 8 <= part.length; i++) {
        expect(text, isNot(contains(part.substring(i, i + 8))), reason: text);
      }
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}

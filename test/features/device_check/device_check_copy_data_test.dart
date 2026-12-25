// test/features/device_check/device_check_copy_data_test.dart

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:sis/features/device_check/data/phone_device_tries.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../../support/device_check_fakes.dart';

const userId = 'acc-7f3a9c1e-user-id';
const leak = 'ali@mail.test ${DriveGooglePlatform.token} $userId';
const secrets = [
  DriveGooglePlatform.token,
  'ali@mail.test',
  '1100220033',
  userId,
];

Future<String> everyButton(DeviceTries tries, http.Client web) async {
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
    await press((t, _) => t.write(i));
    await press((t, _) => t.read(i));
    await press((t, _) => t.delete(i));
  }
  await press((t, s) => t.speed(5, s));
  await press((t, _) => t.askDrive());
  await press((t, _) => t.listDrive());
  await press((t, _) => t.blockStoreStatus());
  await press((t, _) => t.cleanUp());
  final s = c.read(deviceCheckProvider);
  return [s.facts, ...s.results.values.map((r) => r.reason)].join('\n');
}

class Loud extends DriveGooglePlatform {
  @override
  Future<ClientAuthorizationTokenData?> clientAuthorizationTokensForScopes(
    ClientAuthorizationTokensForScopesParameters params,
  ) async {
    throw GoogleSignInException(
      code: GoogleSignInExceptionCode.unknownError,
      description: leak,
    );
  }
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
    FlutterSecureStorage.setMockInitialValues({});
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

  test('success: google.granted = true', () async {
    google.granted = true;
    final text = await everyButton(tries, drive.client);
    for (final s in secrets) {
      expect(text, isNot(contains(s)), reason: text);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Drive error', () async {
    google.granted = true;
    final web = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': {'message': leak},
        }),
        500,
      ),
    );
    final text = await everyButton(tries, web);
    for (final s in secrets) {
      expect(text, isNot(contains(s)), reason: text);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Google error', () async {
    GoogleSignInPlatform.instance = Loud();
    final text = await everyButton(tries, drive.client);
    for (final s in secrets) {
      expect(text, isNot(contains(s)), reason: text);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Google not ready', () async {
    tries = PhoneDeviceTries(
      client,
      ensureGoogle: () async => throw GoogleSignInException(
        code: GoogleSignInExceptionCode.clientConfigurationError,
        description: leak,
      ),
    );
    final text = await everyButton(tries, drive.client);
    for (final s in secrets) {
      expect(text, isNot(contains(s)), reason: text);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}

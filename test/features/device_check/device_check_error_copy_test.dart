import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:sis/features/device_check/data/phone_device_tries.dart';
import 'package:sis/features/device_check/presentation/device_check_page.dart';

import '../../support/device_check_fakes.dart';

const words = 'tok-SECRETWORD ali@mail.test acc-7f3a9c1e';

void main() {
  final cases = <String, String>{
    'plain': 'boom_code-1',
    '40 chars': 'a' * 40,
    '41 chars': 'a' * 41,
    'other characters': 'bad code ali@mail.test',
  };

  for (final entry in cases.entries) {
    testWidgets('error code ${entry.key}', (WidgetTester t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      DevicePhone().install();
      GoogleSignInPlatform.instance = DriveGooglePlatform();

      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            throw PlatformException(code: entry.value, message: words),
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      var copied = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });

      final client = SupabaseClient(
        'http://supabase.test',
        'k',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );

      await t.pumpWidget(
        ProviderScope(
          overrides: [
            deviceTriesProvider.overrideWithValue(
              PhoneDeviceTries(client, ensureGoogle: () async {}),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DeviceCheckPage(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }

      await t.tap(find.text('Read').at(1));
      await t.pumpAndSettle();

      expect(find.textContaining('tok-SECRETWORD'), findsWidgets);

      await t.tap(find.text('Copy results'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 3));

      final expected =
          entry.key == '41 chars' || entry.key == 'other characters'
          ? 'other'
          : entry.value;
      expect(
        copied,
        contains('Error: PlatformException $expected.'),
        reason: copied,
      );
      for (final s in ['tok-SECRETWORD', 'ali@mail.test', 'acc-7f3a9c1e']) {
        expect(copied, isNot(contains(s)), reason: copied);
      }

      Navigator.of(t.element(find.byType(DeviceCheckPage))).pop();
      await t.pumpAndSettle();
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.textContaining('tok-SECRETWORD'), findsNothing);

      debugDefaultTargetPlatformOverride = null;
      client.dispose();
    });
  }
}

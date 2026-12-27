// test/features/update/flexible_update_result_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/features/update/data/play_update_repository.dart';
import 'package:sis/features/update/domain/update_repository.dart';
import 'package:sis/features/update/domain/update_state.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/fakes.dart';

const _inAppUpdate = MethodChannel('de.ffuf.in_app_update/methods');

void info({String build = '105', String version = '0.6.0'}) =>
    PackageInfo.setMockInitialValues(
      appName: 'SIS',
      packageName: 'com.esd.sis',
      version: version,
      buildNumber: build,
      buildSignature: '',
    );

class _Play implements UpdateRepository {
  _Play(SupabaseClient c) : real = PlayUpdateRepository(c);
  final PlayUpdateRepository real;
  @override
  Future<int> installedBuild() async => 105;
  @override
  Future<String> installedVersion() async => '0.6.0';
  @override
  Future<Result<int>> minSupportedBuild() async => const Ok(1);
  @override
  Future<Result<PlayUpdateCheck>> checkForUpdate() async =>
      const Ok(PlayUpdateCheck(offeredBuild: 107));
  @override
  Future<void> startFlexibleUpdate() => real.startFlexibleUpdate();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> playCalls;
  late SupabaseClient dead;

  setUp(() {
    playCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, (call) async {
          playCalls.add(call.method);
          throw MissingPluginException(
            'No implementation found for '
            '${call.method} on channel ${_inAppUpdate.name}',
          );
        });
    info();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, null);
  });

  setUp(() {
    dead = SupabaseClient(
      'http://supabase.test',
      'k',
      httpClient: MockClient(
        (_) async => throw http.ClientException('Failed host lookup'),
      ),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
  });

  tearDown(() => dead.dispose());

  ProviderContainer make() => ProviderContainer.test(
    overrides: [
      runtimeConfigProvider.overrideWithValue(
        const RuntimeConfig(
          supabaseUrl: 'https://x.supabase.co',
          supabasePublishableKey: 'k',
          googleWebClientId: 'c',
        ),
      ),
      authRepositoryProvider.overrideWithValue(FakeAuth(session: true)),
      updateRepositoryProvider.overrideWithValue(_Play(dead)),
    ],
  );

  test(
    'control: a flexible download that succeeds is ready to restart',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_inAppUpdate, (call) async {
            playCalls.add(call.method);
            return null; // success
          });

      final c = make();
      await c.read(sessionControllerProvider.future);
      await Future<void>.delayed(Duration.zero);
      final s = await c.read(updateControllerProvider.future);
      expect(s, isA<UpdateAvailableFlexible>());

      final seen = <UpdateState>[];
      c.listen(updateControllerProvider, (_, n) {
        final v = n.value;
        if (v != null) seen.add(v);
      });

      await c.read(updateControllerProvider.notifier).download();

      expect(playCalls, contains('startFlexibleUpdate'));
      expect(
        c.read(updateControllerProvider).requireValue,
        isA<UpdateReadyToInstall>(),
      );
    },
  );

  test('refused by the user: the offer stays', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, (call) async {
          playCalls.add(call.method);
          throw PlatformException(code: 'USER_DENIED_UPDATE');
        });

    final c = make();
    await c.read(sessionControllerProvider.future);
    await Future<void>.delayed(Duration.zero);
    final s = await c.read(updateControllerProvider.future);
    expect(s, isA<UpdateAvailableFlexible>());

    final seen = <UpdateState>[];
    c.listen(updateControllerProvider, (_, n) {
      final v = n.value;
      if (v != null) seen.add(v);
    });

    await c.read(updateControllerProvider.notifier).download();

    expect(playCalls, contains('startFlexibleUpdate'));
    final v = c.read(updateControllerProvider).requireValue;
    expect(v, isA<UpdateAvailableFlexible>());
    expect((v as UpdateAvailableFlexible).versionCode, 107);
    expect(seen.whereType<UpdateReadyToInstall>(), isEmpty);
  });

  test('Play reports failure: the offer stays', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, (call) async {
          playCalls.add(call.method);
          throw PlatformException(code: 'IN_APP_UPDATE_FAILED');
        });

    final c = make();
    await c.read(sessionControllerProvider.future);
    await Future<void>.delayed(Duration.zero);
    final s = await c.read(updateControllerProvider.future);
    expect(s, isA<UpdateAvailableFlexible>());

    final seen = <UpdateState>[];
    c.listen(updateControllerProvider, (_, n) {
      final v = n.value;
      if (v != null) seen.add(v);
    });

    await c.read(updateControllerProvider.notifier).download();

    expect(playCalls, contains('startFlexibleUpdate'));
    final v = c.read(updateControllerProvider).requireValue;
    expect(v, isA<UpdateAvailableFlexible>());
    expect((v as UpdateAvailableFlexible).versionCode, 107);
    expect(seen.whereType<UpdateReadyToInstall>(), isEmpty);
  });
}

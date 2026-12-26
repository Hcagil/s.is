// test/features/update/update_now_blocked_page_test.dart
import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/update/presentation/update_required_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/features/update/data/play_update_repository.dart';
import 'package:sis/features/update/domain/update_repository.dart';
import 'package:sis/features/update/domain/update_state.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../support/fakes.dart';
import '../../support/url_launcher_platform.dart';
import '../../support/store_channel.dart';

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
  Future<Result<int>> minSupportedBuild() async => const Ok(110);
  @override
  Future<Result<PlayUpdateCheck>> checkForUpdate() async =>
      const Ok(PlayUpdateCheck());
  @override
  Future<void> startImmediateUpdate() => real.startImmediateUpdate();
  @override
  Future<bool> openStoreListing() => real.openStoreListing();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakePlay {
  bool offers = true; // Play has an update now
  bool allowed = true; // immediate update allowed
  bool checkFails = false; // no Google services
  Duration checkDelay = Duration.zero;
  bool checkSilent = false; // never answers
  int windows = 0; // Play's full-screen update windows shown
  final calls = <String>[];
  Completer<Object?>? window;
  bool _checked = false, _usable = false;
  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    if (call.method == 'checkForUpdate') {
      if (checkSilent) return Completer<Object?>().future;
      if (checkDelay > Duration.zero) await Future<void>.delayed(checkDelay);
      if (checkFails) throw PlatformException(code: 'TASK_FAILURE');
      _checked = true;
      _usable = offers && allowed;
      return <String, Object?>{
        'updateAvailability': offers ? 2 : 1,
        'immediateAllowed': offers && allowed,
        'immediateAllowedPreconditions': <int>[],
        'flexibleAllowed': false,
        'flexibleAllowedPreconditions': <int>[],
        'availableVersionCode': 110,
        'installStatus': 0,
        'packageName': 'com.esd.sis',
        'clientVersionStalenessDays': null,
        'updatePriority': 0,
      };
    }
    if (call.method == 'performImmediateUpdate') {
      if (!_checked) throw PlatformException(code: 'REQUIRE_CHECK_FOR_UPDATE');
      if (!_usable) return Completer<Object?>().future;
      _usable = false;
      windows++;
      window = Completer<Object?>();
      return window!.future;
    }
    throw MissingPluginException();
  }

  void close([String? code]) => code == null
      ? window!.complete(null)
      : window!.completeError(PlatformException(code: code));
}

late FakePlay play;
late FakeUrlLauncherPlatform urls;
late FakeStore store;
late SupabaseClient dead;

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

Future<ProviderContainer> mount(
  WidgetTester t, {
  Locale locale = const Locale('en'),
}) async {
  final c = make();
  c.listen(updateControllerProvider, (_, _) {});
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const UpdateRequiredScreen(installed: 105, minimum: 110),
      ),
    ),
  );
  await second(t);
  expect(c.read(updateControllerProvider).value, isA<UpdateRequired>());
  return c;
}

Future<void> second(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tap(WidgetTester t, [String label = 'Update now']) async {
  await t.tap(find.text(label));
  await second(t);
}

Future<void> stillBlocked(WidgetTester t, ProviderContainer c) async {
  expect(c.read(updateControllerProvider).value, isA<UpdateRequired>());
  expect(find.byType(UpdateRequiredScreen), findsOneWidget);
  await t.pumpWidget(const SizedBox());
  c.dispose();
  await t.pump(const Duration(minutes: 1));
}

void storeOpened() {
  expect(store.calls, ['openPlayListing']);
  expect(urls.launches, isEmpty);
}

void storeNotOpened() {
  expect(store.calls, isEmpty);
  expect(urls.launches, isEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    play = FakePlay();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, play.handle);
    UrlLauncherPlatform.instance = urls = FakeUrlLauncherPlatform();
    store = FakeStore()..install();
    info();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_inAppUpdate, null);
  });
  tearDown(() {
    store.remove();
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

  testWidgets(
    'Play offers it now: its full-screen update opens, not the store',
    (t) async {
      final c = await mount(t);
      await tap(t);
      expect(play.windows, 1);
      storeNotOpened();
      await stillBlocked(t, c);
    },
  );

  testWidgets(
    'Play said none earlier and still has none: the store page opens',
    (t) async {
      play.offers = false;
      final c = await mount(t);
      await (c.read(updateRepositoryProvider) as _Play).real.checkForUpdate();
      await tap(t);
      expect(play.windows, 0);
      storeOpened();
      await stillBlocked(t, c);
    },
  );

  testWidgets('Play said none earlier but offers it now: full-screen update', (
    t,
  ) async {
    play.offers = false;
    final c = await mount(t);
    await (c.read(updateRepositoryProvider) as _Play).real.checkForUpdate();
    play.offers = true;
    await tap(t);
    expect(play.windows, 1);
    storeNotOpened();
    await stillBlocked(t, c);
  });

  testWidgets('immediate update not allowed: the store page opens', (t) async {
    play.allowed = false;
    final c = await mount(t);
    await tap(t);
    expect(play.windows, 0);
    storeOpened();
    await stillBlocked(t, c);
  });

  for (final code in [null, 'USER_DENIED_UPDATE', 'IN_APP_UPDATE_FAILED']) {
    testWidgets(
      'second tap after the window closed with $code opens a new window',
      (t) async {
        final c = await mount(t);
        await tap(t);
        expect(play.windows, 1);
        play.close(code);
        await second(t);
        store.calls.clear();
        urls.launches.clear();
        await tap(t);
        expect(play.windows, 2);
        await stillBlocked(t, c);
      },
    );
  }

  for (final code in ['USER_DENIED_UPDATE', 'IN_APP_UPDATE_FAILED']) {
    testWidgets('$code: the store page opens', (t) async {
      final c = await mount(t);
      await tap(t);
      expect(play.windows, 1);
      play.close(code);
      await second(t);
      storeOpened();
      await stillBlocked(t, c);
    });
  }

  testWidgets('window closed with success: no store page', (t) async {
    final c = await mount(t);
    await tap(t);
    expect(play.windows, 1);
    play.close();
    await second(t);
    storeNotOpened();
    await stillBlocked(t, c);
  });

  testWidgets('Play answers just inside the limit (699 ms): its update opens', (
    t,
  ) async {
    play.checkDelay = const Duration(milliseconds: 699);
    final c = await mount(t);
    await tap(t);
    expect(play.windows, 1);
    storeNotOpened();
    await stillBlocked(t, c);
  });

  testWidgets(
    'Play answers just past the limit (701 ms): store page, the late answer does nothing',
    (t) async {
      play.checkDelay = const Duration(milliseconds: 701);
      final c = await mount(t);
      await tap(t);
      await second(t);
      storeOpened();

      expect(play.windows, 0);
      expect(play.calls, isNot(contains('performImmediateUpdate')));
      await stillBlocked(t, c);
    },
  );

  testWidgets('no Google services: the store page opens', (t) async {
    play.checkFails = true;
    final c = await mount(t);
    await tap(t);
    storeOpened();
    await stillBlocked(t, c);
  });

  testWidgets('Play answers after 300 ms: still the full-screen update', (
    t,
  ) async {
    play.checkDelay = const Duration(milliseconds: 300);
    final c = await mount(t);
    await tap(t);
    expect(play.windows, 1);
    storeNotOpened();
    await stillBlocked(t, c);
  });

  testWidgets('Play never answers: the store page within 1 second', (t) async {
    play.checkSilent = true;
    final c = await mount(t);
    await tap(t);
    storeOpened();
    await stillBlocked(t, c);
  });

  testWidgets('Play answers after 3 s: the store page within 1 second', (
    t,
  ) async {
    play.checkDelay = const Duration(seconds: 3);
    final c = await mount(t);
    await tap(t);
    storeOpened();
    await stillBlocked(t, c);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the store channel never answers: web page within 1 second', (
    t,
  ) async {
    play.checkFails = true;
    store.answer = StoreAnswer.silent;
    final c = await mount(t);
    await tap(t);
    expect(
      urls.launches.map((l) => l.url).join(),
      startsWith('https://play.google.com/'),
    );
    await stillBlocked(t, c);
  });

  testWidgets('the store channel never answers, no web page: the notice', (
    t,
  ) async {
    play.checkFails = true;
    store.answer = StoreAnswer.silent;
    urls.handles = (_) => false;
    final c = await mount(t);
    Set<String> texts() =>
        t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').toSet();
    final before = texts();
    await tap(t);
    expect(texts().difference(before).join(' '), contains('Play'));
    await t.pump(const Duration(seconds: 5));
    await stillBlocked(t, c);
  });

  for (final pair in [const Locale('en'), const Locale('tr')]) {
    final locale = pair;
    final label = locale.languageCode == 'en' ? 'Update now' : 'Şimdi güncelle';
    testWidgets(
      '${locale.languageCode}: nothing can be opened: the notice names Google Play',
      (t) async {
        play.checkFails = true;
        store.answer = StoreAnswer.noPlay;
        urls.handles = (_) => false;
        final c = await mount(t, locale: locale);
        Set<String> texts() => t
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data ?? '')
            .toSet();
        final before = texts();
        await tap(t, label);
        final added = texts().difference(before);
        expect(added.join(' '), contains('Play'));
        expect(added.join(' '), isNot(contains('TestFlight')));
        await t.pump(const Duration(seconds: 5));
        await stillBlocked(t, c);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}

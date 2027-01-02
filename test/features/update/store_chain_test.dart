// test/features/update/store_chain_test.dart
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:sis/features/update/data/play_update_repository.dart';

import '../../support/store_channel.dart';
import '../../support/url_launcher_platform.dart';

const _packageName = 'com.esd.sis';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SupabaseClient dead;
  late FakeStore store;
  late FakeUrlLauncherPlatform urls;

  setUp(() {
    // No network in unit tests: every request fails as it does offline.
    dead = SupabaseClient(
      'http://supabase.test',
      'k',
      httpClient: MockClient(
        (_) async => throw http.ClientException('Failed host lookup'),
      ),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    store = FakeStore()..install();
    UrlLauncherPlatform.instance = urls = FakeUrlLauncherPlatform();
  });

  tearDown(() {
    store.remove();
    dead.dispose();
  });

  group('PlayUpdateRepository.openStoreListing (Android, store channel)', () {
    test('Play opens: true, no web address', () async {
      store.answer = StoreAnswer.opens;
      final repo = PlayUpdateRepository(dead);
      final result = await repo.openStoreListing();

      expect(result, isTrue);
      expect(urls.launches, isEmpty);
      expect(store.calls, ['openPlayListing']);
      expect(urls.launches.where((l) => l.url.startsWith('market:')), isEmpty);
    });

    test('no Play: the https store page opens', () async {
      store.answer = StoreAnswer.noPlay;
      final repo = PlayUpdateRepository(dead);
      final result = await repo.openStoreListing();

      expect(result, isTrue);
      expect(urls.launches, hasLength(1));
      final launch = urls.launches.first;
      final uri = Uri.parse(launch.url);
      expect(uri.scheme, 'https');
      expect(uri.host, 'play.google.com');
      expect(uri.queryParameters['id'], _packageName);
      expect(store.calls, ['openPlayListing']);
      expect(urls.launches.where((l) => l.url.startsWith('market:')), isEmpty);
    });

    test('no Play and nothing opens the web page: false', () async {
      store.answer = StoreAnswer.noPlay;
      urls.handles = (_) => false;
      final repo = PlayUpdateRepository(dead);
      final result = await repo.openStoreListing();

      expect(result, isFalse);
      expect(urls.launches.single.url, startsWith('https://play.google.com/'));
      expect(store.calls, ['openPlayListing']);
      expect(urls.launches.where((l) => l.url.startsWith('market:')), isEmpty);
    });

    test('no Play and the web launch throws: false, no throw', () async {
      store.answer = StoreAnswer.noPlay;
      urls.launchThrows = PlatformException(code: 'ACTIVITY_NOT_FOUND');
      final repo = PlayUpdateRepository(dead);
      final result = await repo.openStoreListing();

      expect(result, isFalse);
      expect(urls.launches.single.url, startsWith('https://play.google.com/'));
      expect(store.calls, ['openPlayListing']);
      expect(urls.launches.where((l) => l.url.startsWith('market:')), isEmpty);
    });

    test('channel error: the https store page opens, no throw', () async {
      store.answer = StoreAnswer.error;
      final repo = PlayUpdateRepository(dead);
      final result = await repo.openStoreListing();

      expect(result, isTrue);
      expect(urls.launches, hasLength(1));
      final uri = Uri.parse(urls.launches.first.url);
      expect(uri.scheme, 'https');
      expect(uri.host, 'play.google.com');
      expect(uri.queryParameters['id'], _packageName);
      expect(store.calls, ['openPlayListing']);
      expect(urls.launches.where((l) => l.url.startsWith('market:')), isEmpty);
    });
  });
}

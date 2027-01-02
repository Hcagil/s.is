@Tags(['integration'])
library;

// ignore_for_file: invalid_use_of_internal_member
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/presence/data/supabase_presence_repository.dart';
import 'package:sis/features/presence/domain/presence_repository.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/data/supabase_profile_repository.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/video_fakes.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _password = 'int-pw';

Future<SupabaseClient> _signIn(String email, String url) async {
  final client = SupabaseClient(
    url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    await client.auth.signInWithPassword(email: email, password: _password);
  } on AuthException {
    await client.auth.signUp(email: email, password: _password);
  }
  expect(client.auth.currentUser, isNotNull, reason: 'sign-in failed');
  expect(
    await client.rpc('activate_session'),
    isTrue,
    reason: 'activate_session refused an allowlisted user',
  );
  return client;
}

Future<T> eventually<T>(
  T Function() read,
  bool Function(T) matches, {
  Duration timeout = const Duration(seconds: 25),
  String reason = '',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final value = read();
    if (matches(value)) return value;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  fail('timed out after $timeout: $reason');
}

Future<void> never<T>(
  T Function() read,
  bool Function(T) happened, {
  Duration window = const Duration(seconds: 5),
  required String reason,
}) async {
  final deadline = DateTime.now().add(window);
  while (DateTime.now().isBefore(deadline)) {
    if (happened(read())) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

class _Proxy {
  late final ServerSocket _server;
  final _sockets = <Socket>[];
  bool down = false;

  /// A write reaches the server, its answer never comes back.
  bool loseAnswers = false;

  Future<String> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((client) async {
      if (down) {
        client.destroy();
        return;
      }
      final up = await Socket.connect(
        Uri.parse(_url).host,
        Uri.parse(_url).port,
      );
      _sockets.addAll([client, up]);
      client.done.catchError((Object _) {});
      up.done.catchError((Object _) {});
      var doomed = false;
      client.listen(
        (data) {
          final line = String.fromCharCodes(data.take(12));
          if (loseAnswers &&
              (line.startsWith('PATCH ') || line.startsWith('POST /rest/'))) {
            doomed = true;
          }
          up.add(data);
        },
        onDone: up.destroy,
        onError: (Object _) => up.destroy(),
      );
      up.listen(
        (data) => doomed ? client.destroy() : client.add(data),
        onDone: client.destroy,
        onError: (Object _) => client.destroy(),
      );
    });
    return 'http://127.0.0.1:${_server.port}';
  }

  void cut() {
    down = true;
    for (final s in _sockets) {
      s.destroy();
    }
    _sockets.clear();
  }

  void restore() {
    down = false;
  }

  Future<void> stop() => _server.close();
}

class Account {
  Account(this.client);
  final SupabaseClient client;
  String get id => client.auth.currentUser!.id;
  final _containers = <ProviderContainer>[];

  ProviderContainer container({PresenceRepository? presence}) {
    final c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        presenceRepositoryProvider.overrideWithValue(
          presence ?? SupabasePresenceRepository(client),
        ),
        profileRepositoryProvider.overrideWithValue(
          SupabaseProfileRepository(client),
        ),
        chatRepositoryProvider.overrideWithValue(
          SupabaseChatRepository(client),
        ),
      ],
    );
    c.listen(ownProfileProvider, (_, _) {});
    _containers.add(c);
    return c;
  }

  Future<void> share({required bool presence, required bool typing}) async {
    final r = await SupabaseProfileRepository(client)
        .save(sharePresence: presence, shareTyping: typing);
    expect(r, isA<Ok<OwnProfile>>(), reason: 'could not set sharing');
  }

  Future<void> reset() async {
    for (final c in _containers) {
      c.dispose();
    }
    _containers.clear();
    await client.removeAllChannels();
    await share(presence: true, typing: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Account yara;
  late Account zane;
  late _Proxy proxy;

  setUpAll(() async {
    proxy = _Proxy();
    final proxyUrl = await proxy.start();
    yara = Account(await _signIn('yara@mail.test', _url));
    zane = Account(await _signIn('zane@mail.test', proxyUrl));
  });

  setUp(() async {
    await yara.share(presence: true, typing: true);
    await zane.share(presence: true, typing: true);
  });

  tearDown(() async {
    proxy.loseAnswers = false;
    await yara.reset();
    await zane.reset();
  });

  tearDownAll(() async {
    await yara.client.dispose();
    await zane.client.dispose();
    await proxy.stop();
  });

  test('sharing off, the answer is lost: he leaves at once, stays out, and '
      'his switch shows off', () async {
    final y = yara.container();
    y.listen(onlineMembersProvider, (_, _) {});
    final z = zane.container();
    z.listen(onlineMembersProvider, (_, _) {});
    bool seen() => y.read(onlineMembersProvider).contains(zane.id);
    await eventually(seen, (v) => v, reason: 'setup: yara sees zane');
    await z.read(ownProfileProvider.future);

    proxy.loseAnswers = true;
    final r = await z
        .read(ownProfileProvider.notifier)
        .setSharing(presence: false);
    expect(r, isA<Err<OwnProfile>>(), reason: 'setup: the answer was lost');
    final saved = await SupabaseProfileRepository(zane.client).load();
    expect(
      (saved as Ok<OwnProfile>).value.sharePresence,
      isFalse,
      reason: 'setup: the server saved off',
    );

    await eventually(
      seen,
      (v) => !v,
      timeout: const Duration(seconds: 5),
      reason: 'still visible after switching off',
    );
    await never(
      seen,
      (v) => v,
      window: const Duration(seconds: 10),
      reason: 'came back after switching off',
    );
    proxy.loseAnswers = false;
    await eventually(
      () => z.read(ownProfileProvider).value?.sharePresence,
      (v) => v == false,
      reason: 'the switch never showed the real value',
    );
  });
}

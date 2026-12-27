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
      client.listen(
        up.add,
        onDone: up.destroy,
        onError: (Object _) => up.destroy(),
      );
      up.listen(
        client.add,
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
  late String proxyUrl;

  setUpAll(() async {
    proxy = _Proxy();
    proxyUrl = await proxy.start();
    yara = Account(await _signIn('yara@mail.test', _url));
    zane = Account(await _signIn('zane@mail.test', proxyUrl));
  });

  setUp(() async {
    await yara.share(presence: true, typing: true);
    await zane.share(presence: true, typing: true);
  });

  tearDown(() async {
    proxy.restore();
    await yara.reset();
    await zane.reset();
  });

  tearDownAll(() async {
    await yara.client.dispose();
    await zane.client.dispose();
    await proxy.stop();
  });

  bool joined() => zane.client.getChannels().any(
    (c) => c.topic == 'realtime:presence:members' && c.isJoined,
  );

  test(
    'sharing on: seen again after the connection dropped and came back',
    () async {
      final y = yara.container();
      y.listen(onlineMembersProvider, (_, _) {});
      final z = zane.container();
      z.listen(onlineMembersProvider, (_, _) {});

      await eventually(
        () => y.read(onlineMembersProvider),
        (s) => s.contains(zane.id),
        reason: 'yara never saw zane online',
      );

      proxy.cut();

      await eventually(
        () => y.read(onlineMembersProvider),
        (s) => !s.contains(zane.id),
        reason: 'yara still sees zane after drop',
      );

      proxy.restore();

      await eventually(
        joined,
        (j) => j,
        timeout: const Duration(seconds: 45),
        reason: 'zane never rejoined',
      );

      await eventually(
        () => y.read(onlineMembersProvider),
        (s) => s.contains(zane.id),
        timeout: const Duration(seconds: 20),
        reason: 'rejoined but never announced again',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('control: zane sees yara again after the drop', () async {
    final y = yara.container();
    y.listen(onlineMembersProvider, (_, _) {});
    final z = zane.container();
    z.listen(onlineMembersProvider, (_, _) {});

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      reason: 'yara never saw zane online',
    );

    proxy.cut();

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => !s.contains(zane.id),
      reason: 'yara still sees zane after drop',
    );

    proxy.restore();

    await eventually(
      joined,
      (j) => j,
      timeout: const Duration(seconds: 45),
      reason: 'zane never rejoined',
    );

    await eventually(
      () => z.read(onlineMembersProvider),
      (s) => s.contains(yara.id),
      timeout: const Duration(seconds: 20),
      reason: 'zane never announced again',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('sharing off: never announced, also not after coming back', () async {
    // Before the phone starts: a write behind a running phone races its own
    // profile load, and it then announces itself with the old choice.
    await zane.share(presence: false, typing: true);

    final y = yara.container();
    y.listen(onlineMembersProvider, (_, _) {});
    final z = zane.container();
    z.listen(onlineMembersProvider, (_, _) {});

    await eventually(
      () => z.read(onlineMembersProvider),
      (s) => s.contains(yara.id),
      reason: 'zane never saw yara online',
    );

    await never(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      reason: 'yara still sees zane after opt-out',
    );

    proxy.cut();

    proxy.restore();

    await eventually(
      joined,
      (j) => j,
      timeout: const Duration(seconds: 45),
      reason: 'zane never rejoined',
    );

    await never(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      window: const Duration(seconds: 10),
      reason: 'announced although sharing is off',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('sharing switched off in the app: gone, and never back after coming '
      'back', () async {
    final y = yara.container();
    y.listen(onlineMembersProvider, (_, _) {});
    final z = zane.container();
    z.listen(onlineMembersProvider, (_, _) {});

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      reason: 'yara never saw zane online',
    );

    final r = await z
        .read(ownProfileProvider.notifier)
        .setSharing(presence: false);
    expect(r, isA<Ok<OwnProfile>>(), reason: 'the switch was refused');

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => !s.contains(zane.id),
      timeout: const Duration(seconds: 5),
      reason: 'yara still sees zane after he switched sharing off',
    );

    await never(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      reason: 'zane came back after he switched sharing off',
    );

    proxy.cut();
    await eventually(joined, (j) => !j, reason: 'zane never dropped');
    proxy.restore();

    await eventually(
      joined,
      (j) => j,
      timeout: const Duration(seconds: 45),
      reason: 'zane never rejoined',
    );

    await never(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      window: const Duration(seconds: 10),
      reason: 'announced again although sharing is off',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}

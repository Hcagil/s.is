@Tags(['integration'])
library;

// ignore_for_file: invalid_use_of_internal_member
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:sis/core/failure.dart';

import '../support/video_fakes.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/presence/data/supabase_presence_repository.dart';
import 'package:sis/features/presence/domain/presence_repository.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/data/supabase_profile_repository.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _password = 'int-pw';

Future<SupabaseClient> _signIn(SupabaseClient client, String email) async {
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

class Account {
  Account(this.client);
  final SupabaseClient client;
  String get id => client.auth.currentUser!.id;
  final _containers = <ProviderContainer>[];

  ProviderContainer container({PresenceRepository? presence}) {
    final c = ProviderContainer.test(
      overrides: [
        presenceRepositoryProvider.overrideWithValue(
          presence ?? SupabasePresenceRepository(client),
        ),
        profileRepositoryProvider.overrideWithValue(
          SupabaseProfileRepository(client),
        ),
        chatRepositoryProvider.overrideWithValue(
          SupabaseChatRepository(client),
        ),
        ...videoOverrides(),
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

void background() {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(s);
  }
}

void foreground() {
  for (final s in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(s);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});

  late Account yara;
  late Account zane;

  setUpAll(() async {
    await Supabase.initialize(
      url: _url,
      publishableKey: _key,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
    final client = Supabase.instance.client;
    await _signIn(client, 'yara@mail.test');
    yara = Account(
      await _signIn(
        SupabaseClient(
          _url,
          _key,
          authOptions: const AuthClientOptions(
            authFlowType: AuthFlowType.implicit,
          ),
        ),
        'yara@mail.test',
      ),
    );
    zane = Account(await _signIn(Supabase.instance.client, 'zane@mail.test'));
  });

  setUp(() async {
    await yara.share(presence: true, typing: true);
    await zane.share(presence: true, typing: true);
  });

  tearDown(() async {
    foreground();
    await yara.reset();
    await zane.reset();
  });

  tearDownAll(() async {
    await yara.client.dispose();
    await Supabase.instance.dispose();
  });

  bool joined() => zane.client.getChannels().any(
    (c) => c.topic == 'realtime:presence:members' && c.isJoined,
  );

  test('sharing on: seen again after the app was in the background', () async {
    final y = yara.container();
    y.listen(onlineMembersProvider, (_, _) {});
    final z = zane.container();
    z.listen(onlineMembersProvider, (_, _) {});

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => s.contains(zane.id),
      reason: 'yara never saw zane online',
    );

    background();

    await eventually(
      () => y.read(onlineMembersProvider),
      (s) => !s.contains(zane.id),
      reason: 'yara still sees zane in the background',
    );

    foreground();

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
      reason: 'back from background but never announced again',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'control: zane sees yara who came online while he was in the background',
    () async {
      final z = zane.container();
      z.listen(onlineMembersProvider, (_, _) {});
      await eventually(
        () => z.read(onlineMembersProvider),
        (s) => s.contains(zane.id),
        reason: 'zane never online',
      );
      background();
      await Future<void>.delayed(const Duration(seconds: 3));
      final y = yara.container();
      y.listen(onlineMembersProvider, (_, _) {});
      await eventually(
        () => y.read(onlineMembersProvider),
        (s) => s.contains(yara.id),
        reason: 'yara never online',
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        z.read(onlineMembersProvider),
        isNot(contains(yara.id)),
        reason: 'zane saw yara while in the background',
      );
      foreground();
      await eventually(
        () => z.read(onlineMembersProvider),
        (s) => s.contains(yara.id),
        timeout: const Duration(seconds: 45),
        reason: 'zane never reconnected',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

@Tags(['integration'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/black_hole_relay.dart';
import '../support/reach.dart';
import '../support/video_fakes.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

Future<SupabaseClient> _signedIn(String email, String url) async {
  final client = SupabaseClient(
    url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    await client.auth.signInWithPassword(email: email, password: _pw);
  } on AuthException {
    await client.auth.signUp(email: email, password: _pw);
  }
  expect(client.auth.currentUser, isNotNull, reason: 'sign-in failed');
  expect(await client.rpc('activate_session'), isTrue);
  return client;
}

String _stamp(String what) => '$what ${DateTime.now().microsecondsSinceEpoch}';

class _Allowed extends SessionController {
  _Allowed(this.member);
  final Member member;
  @override
  Future<SessionState> build() async => Allowed(member);
}

Future<void> eventually(bool Function() ok, String reason) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!ok()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out: $reason');
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

  SupabaseClient? sigClient;
  SupabaseClient? rhoClient;
  SupabaseChatRepository? sig;
  late String chat;
  late BlackHoleRelay relay;
  late String relayUrl;
  late int rejoins;

  setUpAll(() async {
    relay = BlackHoleRelay(Uri.parse(_url));
    relayUrl = await relay.start();
    sigClient = await _signedIn('sig@mail.test', _url);
    rhoClient = await _signedIn('rho@mail.test', _url);
    sig = SupabaseChatRepository(sigClient!);
    await findByTag(rhoClient!, [sigClient!]);
    chat = (await SupabaseChatRepository(rhoClient!).startDirectConversation(
      sigClient!.auth.currentUser!.id,
    ) as Ok<String>).value;
    expect(
      await sig!.send(
        id: randomMessageId(),
        conversationId: chat,
        body: _stamp('seed'),
      ),
      isA<Ok<Message>>(),
    );
    await rhoClient!.dispose();
  });

  tearDownAll(() async {
    await sigClient?.dispose();
    await relay.stop();
  });

  Future<SupabaseClient> phoneClient() async {
    relay.log.clear();
    addTearDown(relay.open);
    final p = await _signedIn('rho@mail.test', relayUrl);
    addTearDown(p.dispose);
    return p;
  }

  ProviderContainer build(SupabaseClient phone, void Function() onRejoin) {
    final rejoined = StreamController<void>.broadcast();
    addTearDown(rejoined.close);
    final repo = SupabaseChatRepository(
      phone,
      onRejoin: () {
        onRejoin();
        rejoined.add(null);
      },
    );
    final c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(repo),
        realtimeRejoinedProvider.overrideWithValue(rejoined.stream),
        sessionControllerProvider.overrideWith(
          () => _Allowed(
            Member(userId: phone.auth.currentUser!.id, displayName: 'Rho'),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(liveCatchUpProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    return c;
  }

  bool has(ProviderContainer c, String body) =>
      (c.read(conversationListProvider).value ?? const <Conversation>[]).any(
        (x) => x.id == chat && x.lastMessage == body,
      );

  Future<double?> secondsUntil(bool Function() ok, {int max = 150}) async {
    final sw = Stopwatch()..start();
    while (sw.elapsed.inMilliseconds < max * 1000) {
      if (ok()) return sw.elapsedMilliseconds / 1000;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return null;
  }

  Future<void> ready(ProviderContainer c, SupabaseClient phone) async {
    await c.read(sessionControllerProvider.future);
    await c.read(conversationListProvider.future);
    await eventually(() {
      final cs = phone.getChannels();
      return cs.isNotEmpty && cs.every((c) => c.canPush);
    }, 'the subscription never joined');
    await Future<void>.delayed(const Duration(seconds: 3));
    final live = _stamp('live');
    await sig!.send(id: randomMessageId(), conversationId: chat, body: live);
    await eventually(() => has(c, live), 'live first');
  }

  void report(String name, double? s, int rejoins) {
    debugPrint('RESULT $name: $s s, rejoins=$rejoins');
    for (final l in relay.log) {
      debugPrint(l);
    }
  }

  setUp(() => rejoins = 0);

  test('run 1: cut without a close for 40 s, the list has the missed message within 45 s of the return', () async {
    final phone = await phoneClient();
    final c = build(phone, () => rejoins++);
    await ready(c, phone);
    await relay.nextHeartbeatReply().timeout(const Duration(seconds: 40));
    relay.cut();
    final missed = _stamp('missed');
    await sig!.send(id: randomMessageId(), conversationId: chat, body: missed);
    await Future<void>.delayed(const Duration(seconds: 40));
    expect(has(c, missed), isFalse);
    relay.open();
    final s = await secondsUntil(() => has(c, missed));
    report('run1', s, rejoins);
    expect(s, isNotNull);
    expect(s!, lessThan(45));
  }, timeout: const Timeout(Duration(minutes: 5)));

  for (final refuse in [false, true]) {
    test(
      'run 2 (refuse=$refuse): started without a network, the list has the message within 45 s of the return',
      () async {
        final phone = await phoneClient();
        relay.cut(refuse: refuse);
        final missed = _stamp('missed');
        await sig!.send(
          id: randomMessageId(),
          conversationId: chat,
          body: missed,
        );
        final c = build(phone, () => rejoins++);
        await Future<void>.delayed(const Duration(seconds: 20));
        expect(has(c, missed), isFalse);
        relay.open();
        final s = await secondsUntil(() => has(c, missed));
        report('run2 refuse=$refuse', s, rejoins);
        expect(s, isNotNull);
        expect(s!, lessThan(45));
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  test('a 10 s cut on a surviving connection: the missed message is there within 10 s, without a re-join', () async {
    final phone = await phoneClient();
    final c = build(phone, () => rejoins++);
    await ready(c, phone);
    await relay.nextHeartbeatReply().timeout(const Duration(seconds: 40));
    final before = rejoins;
    relay.cut(hold: true);
    final missed = _stamp('missed');
    await sig!.send(id: randomMessageId(), conversationId: chat, body: missed);
    await Future<void>.delayed(const Duration(seconds: 10));
    expect(has(c, missed), isFalse, reason: 'fixture: held during the cut');
    relay.open();
    final s = await secondsUntil(() => has(c, missed), max: 10);
    report('short', s, rejoins);
    expect(s, isNotNull, reason: 'held bytes were not delivered');
    expect(rejoins, before, reason: 'no re-join');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

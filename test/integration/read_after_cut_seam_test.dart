@Tags(['integration'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/black_hole_relay.dart';
import '../support/drift_stores.dart';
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

Future<void> eventually(
  bool Function() ok,
  String reason, {
  int seconds = 15,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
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
    final dir = Directory.systemTemp.createTempSync('read-after-cut');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storeKey = '0123456789abcdef' * 4;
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
        ...driftStoreOverrides(dir, storeKey),
        chatRepositoryProvider.overrideWithValue(repo),
        realtimeRejoinedProvider.overrideWithValue(rejoined.stream),
        sessionControllerProvider.overrideWith(
          () => _Allowed(
            Member(userId: phone.auth.currentUser!.id, displayName: 'Rho'),
          ),
        ),
      ],
    );
    addTearDown(() => quit(c));
    c.listen(liveCatchUpProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    c.listen(messagesProvider, (_, _) {});
    return c;
  }

  List<String> bodies(ProviderContainer c) => [
    for (final m in c.read(messagesProvider).value ?? const <Message>[]) m.body,
  ];

  Future<Message> sigSays(String body) async => (await sig!.send(
    id: randomMessageId(),
    conversationId: chat,
    body: body,
  ) as Ok<Message>).value;

  Future<bool> readBy(String userId, Message m) async {
    final r = await sig!.readMarks(chat);
    return switch (r) {
      Ok(:final value) => value.any(
        (x) =>
            x.userId == userId &&
            x.readAt != null &&
            !x.readAt!.isBefore(m.createdAt),
      ),
      Err() => false,
    };
  }

  Future<double?> secondsUntilRead(
    String userId,
    Message m, {
    required int max,
  }) async {
    final sw = Stopwatch()..start();
    while (sw.elapsed.inMilliseconds < max * 1000) {
      if (await readBy(userId, m)) return sw.elapsedMilliseconds / 1000;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }

  Future<void> openChat(ProviderContainer c, SupabaseClient phone) async {
    await c.read(sessionControllerProvider.future);
    await c.read(conversationListProvider.future);
    c.read(openConversationProvider.notifier).open(chat);
    await c.read(messagesProvider.future);
    await eventually(() {
      final cs = phone.getChannels();
      return cs.isNotEmpty && cs.every((c) => c.canPush);
    }, 'the subscription never joined');
    await Future<void>.delayed(const Duration(seconds: 3));
    final live = await sigSays(_stamp('live'));
    await eventually(() => bodies(c).contains(live.body), 'live first');
    expect(
      await secondsUntilRead(phone.auth.currentUser!.id, live, max: 10),
      isNotNull,
      reason: 'control: a live message is read',
    );
  }

  void report(String name, double? s, int rejoins) {
    debugPrint('RESULT $name: $s s, rejoins=$rejoins');
    for (final l in relay.log) {
      debugPrint(l);
    }
  }

  setUp(() => rejoins = 0);

  for (final seconds in [20, 70]) {
    test(
      'internet gone $seconds s, every connection lost, and back, the chat open: the sender sees the message as read',
      () async {
        final phone = await phoneClient();
        final c = build(phone, () => rejoins++);
        await openChat(c, phone);
        relay.cut(refuse: true);
        final missed = await sigSays(_stamp('missed'));
        await Future<void>.delayed(Duration(seconds: seconds));
        expect(bodies(c), isNot(contains(missed.body)), reason: 'fixture: cut');
        relay.log.clear();
        relay.open();
        await eventually(
          () => bodies(c).contains(missed.body),
          'missed appears',
          seconds: 60,
        );
        final s = await secondsUntilRead(
          phone.auth.currentUser!.id,
          missed,
          max: 20,
        );
        report('lost, $seconds s', s, rejoins);
        expect(
          s,
          isNotNull,
          reason: 'on the screen, but the sender does not see it as read',
        );
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  test('internet gone 20 s, the connections survive, and back, the chat open: the sender sees the message as read', () async {
    final phone = await phoneClient();
    final c = build(phone, () => rejoins++);
    await openChat(c, phone);
    relay.cut(hold: true);
    final missed = await sigSays(_stamp('missed'));
    await Future<void>.delayed(const Duration(seconds: 20));
    expect(bodies(c), isNot(contains(missed.body)), reason: 'fixture: cut');
    relay.log.clear();
    relay.open();
    await eventually(
      () => bodies(c).contains(missed.body),
      'missed appears',
      seconds: 60,
    );
    final s = await secondsUntilRead(
      phone.auth.currentUser!.id,
      missed,
      max: 20,
    );
    report('survived', s, rejoins);
    expect(
      s,
      isNotNull,
      reason: 'on the screen, but the sender does not see it as read',
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}

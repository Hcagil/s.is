@Tags(['integration'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/busy_host.dart';
import '../support/fakes.dart';
import '../support/file_fakes.dart';
import '../support/reach.dart';
import '../support/video_fakes.dart';
import '../support/waiting_app.dart';

/// The send queue over the real repositories and the real local database, with a door in front (BusyHost) that answers busy or loses an answer.
/// Run with --concurrency=1, TZ=JST-9.
const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _password = 'int-pw';

/// Both read from the real local stack (2026-12-24).
const expiredDb =
    '{"code":"PGRST303","details":null,"hint":null,"message":"JWT expired"}';
const expiredFiles =
    r'{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed","code":"AccessDenied"}';

Future<SupabaseClient> _signedIn(String email) async {
  final client = SupabaseClient(
    _url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    await client.auth.signInWithPassword(email: email, password: _password);
  } on AuthException {
    await client.auth.signUp(email: email, password: _password);
  }
  expect(client.auth.currentUser, isNotNull, reason: 'sign-in failed');
  expect(await client.rpc('activate_session'), isTrue);
  return client;
}

class _As extends SessionController {
  _As(this.id);
  final String id;
  @override
  Future<SessionState> build() async =>
      Allowed(Member(userId: id, displayName: id));
}

void main() {
  HttpOverrides.global = null;
  late SupabaseClient sanaClient, theoClient, busyClient;
  late String sanaId, theoId;
  late BusyHost host;
  late Directory tmp;
  late String club;
  late ProviderContainer c;

  setUpAll(() async {
    sanaClient = await _signedIn('fl-sana@mail.test');
    theoClient = await _signedIn('fl-theo@mail.test');
    sanaId = sanaClient.auth.currentUser!.id;
    theoId = theoClient.auth.currentUser!.id;
  });

  tearDownAll(() async {
    await sanaClient.dispose();
    await theoClient.dispose();
  });

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('waiting-seam');
    final sanaChat = SupabaseChatRepository(sanaClient);
    final title = 'waiting seam ${DateTime.now().microsecondsSinceEpoch}';
    var r = await sanaChat.startGroupConversation(
      title: title,
      memberIds: [theoId],
    );
    if (r is Err<String>) {
      await findByTag(sanaClient, [theoClient]);
      r = await sanaChat.startGroupConversation(
        title: title,
        memberIds: [theoId],
      );
    }
    club = (r as Ok<String>).value;
    host = BusyHost();
    busyClient = await busySignedIn(sanaClient, host);
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(videos: ShrinksAtOnce(tmp.path)),
        chatRepositoryProvider.overrideWithValue(
          SupabaseChatRepository(busyClient),
        ),
        chatFileRepositoryProvider.overrideWithValue(
          SupabaseChatFileRepository(busyClient),
        ),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: '${tmp.path}/kept'),
        ),
        sessionControllerProvider.overrideWith(() => _As(sanaId)),
      ],
    );
    await settled(c);
    c.listen(sendQueueProvider, (_, _) {});
  });

  tearDown(() async {
    c.dispose();
    await busyClient.dispose();
    tmp.deleteSync(recursive: true);
  });

  SendQueueController queue() => c.read(sendQueueProvider.notifier);
  List<String> waiting() => [
    for (final m in c.read(sendQueueProvider)[club] ?? const <Message>[]) m.id,
  ];

  Future<List<String>> addAll(List<void Function()> adds) async {
    final gate = Completer<void>();
    host.hold = gate.future;
    for (var i = 0; i < adds.length; i++) {
      adds[i]();
      for (var n = 0; n < 250 && waiting().length <= i; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(waiting(), hasLength(i + 1));
    }
    final all = waiting();
    host.hold = null;
    gate.complete();
    return all;
  }

  Future<void> drained() async {
    for (var i = 0; i < 1200 && waiting().isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<List<String>> stored() async => [
    for (final r
        in await theoClient
            .from('messages')
            .select('id')
            .eq('conversation_id', club)
            .order('created_at', ascending: true))
      r['id'] as String,
  ];

  String onDisk(String name) =>
      (File('${tmp.path}/$name')..writeAsStringSync('x')).path;

  PickedFile file(String name, String mime, {String? id, int? durationMs}) =>
      PickedFile(
        id: id ?? randomMessageId(),
        path: onDisk(name),
        name: name,
        mime: mime,
        size: 1,
        durationMs: durationMs,
      );

  /// A text, a photo, a video, a file and a voice message, in that order.
  Future<List<String>> addFive() => addAll([
    () => queue().enqueue(club, body: 'hello'),
    () => queue().enqueuePhotos(club, [pickedPng()], body: 'caption'),
    () => queue().enqueueVideo(
      club,
      VideoSource(
        id: randomMessageId(),
        path: onDisk('beach.mov'),
        name: 'Beach day.mov',
        size: 1,
        durationMs: 41000,
        width: 1920,
        height: 1080,
        thumbPath: onDisk('beach.jpg'),
      ),
    ),
    () => queue().enqueueFile(club, file('Booking.pdf', 'application/pdf')),
    () => queue().enqueueFile(
      club,
      file('Voice.m4a', voiceMime, durationMs: 2000),
    ),
  ]);

  /// Everything arrived once, in order, and nothing is left on the phone.
  Future<void> expectAllArrived(List<String> all) async {
    await drained();
    expect(await stored(), all, reason: 'waiting messages were lost');
    expect(waiting(), isEmpty);
    expect(c.read(draftsProvider.notifier).draftFor(club).text, isEmpty);
  }

  test('busy, too many requests, sign-in expired, then fine: all five kinds '
      'arrive once, in order', () async {
    host.script = (n, {required files}) => n >= 30 || n % 6 >= 3
        ? null
        : [
            const BusyAnswer(503),
            const BusyAnswer(429),
            BusyAnswer(
              files ? 400 : 401,
              body: files ? expiredFiles : expiredDb,
            ),
          ][n % 6];
    await expectAllArrived(await addFive());
  }, timeout: const Timeout(Duration(minutes: 4)));

  for (final (name, lost) in [
    ('a 504 from the gateway', const BusyAnswer(504, stored: true)),
    ('a broken connection', const BusyAnswer(0, stored: true)),
  ]) {
    test('stored, but the answer was lost ($name): one copy of each, in '
        'order', () async {
      host.script = (n, {required files}) =>
          !files && n < 20 && n.isEven ? lost : null;
      await expectAllArrived(await addFive());
    }, timeout: const Timeout(Duration(minutes: 4)));
  }

  test('one message the server refuses for good leaves alone, the others '
      'arrive', () async {
    // theo has already used this id: the server can never take it from sana.
    final taken = randomMessageId();
    final his = await SupabaseChatRepository(theoClient)
        .send(id: taken, conversationId: club, body: 'mine');
    expect(his, isA<Ok<Message>>());
    final all = await addAll([
      () => queue().enqueue(club, body: 'before'),
      () => queue().enqueueFile(
        club,
        file('Taken.pdf', 'application/pdf', id: taken),
      ),
      () => queue().enqueue(club, body: 'after'),
    ]);
    await drained();
    expect(await stored(), [
      taken,
      all.first,
      all.last,
    ], reason: 'the messages beside the refused one were lost');
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('a request that never answers is aborted after 2 minutes and tried '
      'again: one copy', () async {
    // status -1: this door never answers; it ends only when the app aborts.
    host.script = (n, {required files}) => n == 0 ? const BusyAnswer(-1) : null;
    final all = await addAll([() => queue().enqueue(club, body: 'hello')]);
    await Future<void>.delayed(const Duration(seconds: 100));
    expect(host.aborted, 0, reason: 'cut before 2 minutes');
    await Future<void>.delayed(const Duration(seconds: 40));
    await drained();
    expect(host.aborted, 1, reason: 'the dead request was left running');
    expect(await stored(), all);
    expect(waiting(), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('Retry-After: the next try waits as long as the server asks', () async {
    host.script = (n, {required files}) =>
        n == 0 ? const BusyAnswer(429, headers: {'retry-after': '6'}) : null;
    final all = await addAll([() => queue().enqueue(club, body: 'hello')]);
    await drained();
    expect(await stored(), all, reason: 'the message was given up');
    expect(
      host.databaseWrites[1].difference(host.databaseWrites[0]),
      greaterThanOrEqualTo(const Duration(milliseconds: 5900)),
      reason: 'tried again before the server allowed it',
    );
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('Retry-After as an HTTP date is obeyed too', () async {
    host.script = (n, {required files}) => n == 0
        ? BusyAnswer(
            429,
            headers: {
              'retry-after': HttpDate.format(
                DateTime.now().add(const Duration(seconds: 20)),
              ),
            },
          )
        : null;
    final all = await addAll([() => queue().enqueue(club, body: 'hello')]);
    await drained();
    expect(await stored(), all);
    expect(
      host.databaseWrites[1].difference(host.databaseWrites[0]),
      greaterThanOrEqualTo(const Duration(seconds: 18)),
      reason: 'tried again before the date the server gave',
    );
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('a Retry-After of ten minutes is cut to one minute', () async {
    host.script = (n, {required files}) =>
        n == 0 ? const BusyAnswer(429, headers: {'retry-after': '600'}) : null;
    final all = await addAll([() => queue().enqueue(club, body: 'hello')]);
    await drained();
    expect(await stored(), all);
    final gap = host.databaseWrites[1].difference(host.databaseWrites[0]);
    expect(gap, greaterThanOrEqualTo(const Duration(seconds: 55)));
    expect(gap, lessThanOrEqualTo(const Duration(seconds: 75)));
  }, timeout: const Timeout(Duration(minutes: 4)));

  test(
    'a huge Retry-After keeps the message and its photo until it is sent',
    () async {
      host.script = (n, {required files}) => n == 0
          ? const BusyAnswer(503, headers: {'retry-after': '9000000000000'})
          : null;
      final all = await addAll([
        () => queue().enqueuePhotos(club, [pickedPng()], body: 'caption'),
      ]);
      await Future<void>.delayed(const Duration(seconds: 10));
      expect(waiting(), all, reason: 'the message was given up');
      // The file and the row each wait once, up to a minute each.
      await drained();
      await drained();
      expect(await stored(), all);
      expect(waiting(), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

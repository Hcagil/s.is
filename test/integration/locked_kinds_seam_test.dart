@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/locked_sender.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/features/chat/data/supabase_locked_file_repository.dart';
import 'package:sis/features/chat/data/supabase_sticker_repository.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_contact.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/drift_stores.dart';
import '../support/fakes.dart';
import '../support/key_directory_fakes.dart';
import '../support/reach.dart';
import '../support/file_fakes.dart';
import '../support/sticker_fakes.dart';
import '../support/video_fakes.dart';

/// Every kind of message between two real phones over the real server: ana's
/// app sends it, the server holds nothing readable of it, ben's app opens it.
/// REAL: queue, locker, Olm, file locking, stores, database, storage. FAKE:
/// the phone's camera, notifications and presence.
///
/// Everything ana sends carries [mark]; it must be in no request she makes.
const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';
const mark = 'ZQXMARK';

/// Everything a phone sent, byte for byte.
class Wire extends http.BaseClient {
  final _inner = http.Client();
  final sent = BytesBuilder();
  final urls = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    urls.add('${request.url}');
    sent.add(utf8.encode('\n${request.method} ${request.url}\n'));
    final body = await request.finalize().toBytes();
    sent.add(body);
    final copy = http.StreamedRequest(request.method, request.url)
      ..headers.addAll(request.headers)
      ..contentLength = body.length;
    copy.sink.add(body);
    copy.sink.close().ignore();
    return _inner.send(copy);
  }

  bool holds(List<int> what) => _find(sent.toBytes(), what);
}

bool _find(List<int> all, List<int> what) {
  outer:
  for (var i = 0; i + what.length <= all.length; i++) {
    for (var j = 0; j < what.length; j++) {
      if (all[i + j] != what[j]) continue outer;
    }
    return true;
  }
  return false;
}

class App {
  App._(this.client, this.wire, this.dir, this.c, this.closeStore);

  final SupabaseClient client;
  final Wire wire;
  final Directory dir;
  final ProviderContainer c;
  final Future<void> Function() closeStore;

  String get id => client.auth.currentUser!.id;
  SendQueueController get queue => c.read(sendQueueProvider.notifier);

  static Future<App> start(String email, {int level = myLockLevel}) async {
    final wire = Wire();
    final client = SupabaseClient(
      _url,
      _key,
      httpClient: wire,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    try {
      await client.auth.signInWithPassword(email: email, password: _pw);
    } on AuthException {
      await client.auth.signUp(email: email, password: _pw);
    }
    expect(await client.rpc('activate_session'), isTrue);
    final id = client.auth.currentUser!.id;
    final dir = await Directory.systemTemp.createTemp('lk-');
    final store = driftStore(id, dir, 'cd' * 32);
    final olm = OlmKeyEngine();
    final account = await olm.create()
      ..generateOneTimeKeys(5)
      ..generateFallbackKey();
    final keys = SupabaseKeyDirectory(client);
    final published = await keys.publish(
      identityKey: account.identityKey,
      signingKey: account.signingKey,
      deviceSignature: account.sign(
        deviceStatement(id, account.identityKey, account.signingKey),
      ),
      oneTimeKeys: account.unpublishedOneTimeKeys,
      fallbackKey: account.unpublishedFallbackKey,
    );
    expect(published, isA<Ok<int>>());
    expect(await keys.setLockLevel(level), isA<Ok<void>>());
    account.markPublished();
    await DriftOlmPickleStore(store).save(account.pickle(FakePickleKeys.key));
    final engine = DriftSessionEngine(
      store: store,
      keys: olm,
      sessions: olm,
      pickleKey: FakePickleKeys(),
    );
    final queue = DriftSendQueueStore(store);
    final cache = FileAttachmentCache(root: () async => dir);
    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: queue),
        queuedCiphertextsProvider.overrideWithValue(queue),
        messageStoreProvider.overrideWithValue(store),
        attachmentCacheProvider.overrideWithValue(cache),
        chatRepositoryProvider.overrideWith(
          (ref) => SupabaseChatRepository(
            client,
            cache: cache,
            opener: ref.read(messageOpenerProvider),
          ),
        ),
        chatFileRepositoryProvider.overrideWithValue(
          SupabaseChatFileRepository(client, httpClient: () => wire),
        ),
        // Main makes the preview smaller; here it only marks that it was asked.
        lockedPreviewProvider.overrideWithValue(
          (preview) async => Uint8List.fromList([...preview, 0x21]),
        ),
        lockedFileRepositoryProvider.overrideWithValue(
          SupabaseLockedFileRepository(client, cache, httpClient: () => wire),
        ),
        stickerRepositoryProvider.overrideWithValue(
          SupabaseStickerRepository(client),
        ),
        recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: dir.path),
        ),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(
          () => DrivenSession(Allowed(Member(userId: id, displayName: 'lk'))),
        ),
        keyEngineProvider.overrideWithValue(olm),
        keyDirectoryProvider.overrideWithValue(keys),
        sessionEngineProvider.overrideWithValue(engine),
        encryptedMessageRepositoryProvider.overrideWithValue(
          SupabaseEncryptedMessageRepository(client),
        ),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    return App._(client, wire, dir, c, store.close);
  }

  Future<void> close() async {
    c.dispose();
    await closeStore();
    await client.dispose();
    await dir.delete(recursive: true);
  }

  Future<void> drained(String chat) async {
    final end = DateTime.now().add(const Duration(seconds: 25));
    while ((c.read(sendQueueProvider)[chat] ?? const []).isNotEmpty) {
      if (DateTime.now().isAfter(end)) fail('the queue did not drain');
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    expect(c.read(draftsProvider.notifier).consumeFailure(chat), isNull);
  }

  Future<Message> read(String chat, String message) async =>
      switch (await c.read(chatRepositoryProvider).messages(chat)) {
        Ok(:final value) => value.firstWhere((m) => m.id == message),
        Err(:final failure) => fail('read: $failure'),
      };
}

T _ok<T>(Result<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final failure) => fail('$failure'),
};

/// A real 1x1 PNG with the mark behind it, so the picture code can read it.
final _photo = Uint8List.fromList([
  ...base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
  ...utf8.encode('$mark-photo-bytes'),
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late App ana, ben;
  late String chat;

  setUpAll(() async {
    ana = await App.start('es-ana@mail.test');
    ben = await App.start('es-ben@mail.test');
    final repo = SupabaseChatRepository(ana.client);
    var r = await repo.startDirectConversation(ben.id);
    if (r is Err) {
      await findTag(ana.client, await tagOf(ben.client), id: ben.id);
      r = await repo.startDirectConversation(ben.id);
    }
    chat = _ok(r);
  });
  tearDownAll(() async {
    await ana.close();
    await ben.close();
  });

  /// The whole row as ben's session may read it, and that it says nothing.
  Future<Map<String, dynamic>> bare(String id) async {
    final row = await ben.client
        .from('messages')
        .select()
        .eq('id', id)
        .single();
    const says = {
      'id', 'conversation_id', 'sender_id', 'created_at', 'updated_at', //
      'reply_to',
      'forwarded', 'ciphertext', 'olm_type', 'body', 'attachment_path',
      'search_text', // folded from the body, which is the same for every row
    };
    for (final e in row.entries) {
      if (says.contains(e.key)) continue;
      expect(e.value, anyOf(isNull, isFalse), reason: '${e.key} is set');
    }
    expect(row['body'], '🔒 Encrypted message');
    expect(row['ciphertext'], isNotNull);
    expect(row['attachment_path'], anyOf(isNull, '$chat/$id.bin'));
    expect(jsonEncode(row), isNot(contains(mark)));
    return row;
  }

  Future<File> file(String name, String content) async {
    final f = File('${ana.dir.path}/$name');
    await f.writeAsString(content, flush: true);
    return f;
  }

  test('a photo with a caption', () async {
    _ok(
      await ana.queue.enqueuePhotos(chat, [
        PickedImage(
          bytes: _photo,
          contentType: 'image/png',
          extension: 'png',
          preview: Uint8List.fromList(utf8.encode('$mark-blur')),
        ),
      ], body: '$mark caption'),
    );
    final id = ana.c.read(sendQueueProvider)[chat]!.single.id;
    await ana.drained(chat);
    final row = await bare(id);

    final stored = await ben.client.storage
        .from('attachments')
        .download(row['attachment_path'] as String);
    expect(_find(stored, utf8.encode(mark)), isFalse);

    final got = await ben.read(chat, id);
    expect(got.body, '$mark caption');
    expect(utf8.decode(got.attachmentPreview!), '$mark-blur!');
    expect(got.file, isNull);
    final bytes = await ben.c
        .read(chatRepositoryProvider)
        .attachmentBytes(got.attachmentPath!);
    expect(_ok(bytes), _photo);
    // The sender sees it too, from this phone.
    final own = await ana.read(chat, id);
    expect(own.body, '$mark caption');
    expect(
      _ok(
        await ana.c
            .read(chatRepositoryProvider)
            .attachmentBytes(own.attachmentPath!),
      ),
      _photo,
    );
  });

  test('a document, a voice note and a video', () async {
    for (final (name, mime, ms, transcript) in [
      ('$mark plan.pdf', 'application/pdf', null, null),
      ('voice.m4a', voiceMime, 4000, '$mark spoken words'),
      ('clip.mp4', 'video/mp4', 9000, null),
    ]) {
      final id = randomMessageId();
      final content = '$mark ${'long content ' * 9000} $name';
      final f = await file('$id.bin', content);
      final cover = await file('$id.jpg', '$mark cover');
      ana.queue.enqueueFile(
        chat,
        PickedFile(
          id: id,
          path: f.path,
          name: name,
          mime: mime,
          size: await f.length(),
          durationMs: ms,
          transcript: transcript,
          waveform: transcript == null ? null : 'A' * voiceBars,
          thumbPath: mime == 'video/mp4' ? cover.path : null,
        ),
      );
      await ana.drained(chat);
      await bare(id);

      final got = await ben.read(chat, id);
      expect(got.file!.name, name);
      expect(got.file!.mime, mime);
      expect(got.file!.durationMs, ms);
      expect(got.file!.transcript, transcript);
      final to = '${ben.dir.path}/$id';
      _ok(
        await ben.c
            .read(chatFileRepositoryProvider)
            .download(got.attachmentPath!, to, expectedSize: got.file!.size),
      );
      expect(await File(to).readAsString(), content);
      if (mime == 'video/mp4') {
        final path = AttachmentRef.parse(got.attachmentPath!).beside('.t');
        final bytes = await ben.c
            .read(chatRepositoryProvider)
            .attachmentBytes('$path');
        expect(utf8.decode(_ok(bytes)), '$mark cover');
      }
    }
  });

  test('a place and a contact', () async {
    final place = ana.queue.enqueueLocation(
      chat,
      SharedLocation.clean(
        lat: 41.0128,
        lng: 28.9744,
        name: '$mark place',
        address: '$mark street',
      ),
    );
    await ana.drained(chat);
    await bare(place.id);
    final got = await ben.read(chat, place.id);
    expect(got.location!.lat, 41.0128);
    expect(got.location!.address, '$mark street');

    final contact = SharedContact.clean('$mark person', '+90 555 000 00 00');
    final sent = await ana.c
        .read(lockedSenderProvider)
        .send(
          Message(
            id: randomMessageId(),
            conversationId: chat,
            senderId: ana.id,
            body: contact.body,
            createdAt: DateTime.now(),
            contact: true,
          ),
        );
    final id = _ok(sent!).id;
    await bare(id);
    final c = await ben.read(chat, id);
    expect(c.contact, isTrue);
    expect(SharedContact.tryParse(c.body)!.phone, contact.phone);
  });

  test('a sticker: the server is not told which one', () async {
    final webp = Uint8List.fromList([
      ...utf8.encode('RIFF'), 0, 0, 0, 0, ...utf8.encode('WEBPVP8 '), //
      ...utf8.encode('$mark sticker picture'),
    ]);
    final made = await ana.c.read(stickerRepositoryProvider).create(webp);
    final sticker = _ok(made);
    final m = ana.queue.enqueueSticker(chat, sticker);
    await ana.drained(chat);
    final row = await bare(m.id);
    expect(jsonEncode(row), isNot(contains(sticker)));
    final got = await ben.read(chat, m.id);
    expect(got.stickerId, sticker);
    final bytes = await ben.c
        .read(chatRepositoryProvider)
        .attachmentBytes(got.attachmentPath!);
    expect(_ok(bytes), webp);
  });

  test('nothing ana sent held a readable word or a key', () {
    // The sticker's own picture went up when she made it, before any chat.
    final all = ana.wire.sent.toBytes();
    final text = latin1.decode(all).replaceAll('$mark sticker picture', '');
    expect(text, isNot(contains(mark)));
    expect(text, isNot(contains('41.0128')));
    // With the file's name before it: three bytes alone also turn up by chance in 370 KB of locked bytes.
    expect(text, isNot(contains('.bin#k=')));
    expect(ana.wire.urls.join(), isNot(contains('%23k')));
  });

  test('a phone with an old app: nothing goes, nothing is lost', () async {
    _ok(await SupabaseKeyDirectory(ben.client).setLockLevel(1));
    addTearDown(
      () => SupabaseKeyDirectory(ben.client).setLockLevel(myLockLevel),
    );
    final sent = await ana.c
        .read(lockedSenderProvider)
        .sendPhoto(
          chat,
          PickedImage(
            bytes: _photo,
            contentType: 'image/png',
            extension: 'png',
          ),
        );
    expect((sent! as Err<Message>).failure, isA<PeerAppOldFailure>());
  });

  test('a new app cannot put a readable photo into the locked chat', () async {
    final r = await SupabaseChatRepository(ana.client).sendImage(
      conversationId: chat,
      image: PickedImage(
        bytes: _photo,
        contentType: 'image/png',
        extension: 'png',
      ),
    );
    expect(r, isA<Err<Message>>());
  });
}

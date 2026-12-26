@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/locked_sender.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_contact.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../support/locked_phone.dart';
import '../support/reach.dart';

/// Every kind of message between two real phones over the real server: ana's
/// app sends it, the server holds nothing readable of it, ben's app opens it.
/// REAL: queue, locker, Olm, file locking, stores, database, storage. FAKE:
/// the phone's camera, notifications and presence.
///
/// Everything ana sends carries [mark]; it must be in no request she makes.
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
    chat = okOf(r);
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
    okOf(
      await ana.queue.enqueuePhotos(chat, [
        PickedImage(
          bytes: photo,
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
    expect(findBytes(stored, utf8.encode(mark)), isFalse);

    final got = await ben.read(chat, id);
    expect(got.body, '$mark caption');
    expect(utf8.decode(got.attachmentPreview!), '$mark-blur!');
    expect(got.file, isNull);
    final bytes = await ben.c
        .read(chatRepositoryProvider)
        .attachmentBytes(got.attachmentPath!);
    expect(okOf(bytes), photo);
    // The sender sees it too, from this phone.
    final own = await ana.read(chat, id);
    expect(own.body, '$mark caption');
    expect(
      okOf(
        await ana.c
            .read(chatRepositoryProvider)
            .attachmentBytes(own.attachmentPath!),
      ),
      photo,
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
      okOf(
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
        expect(utf8.decode(okOf(bytes)), '$mark cover');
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
    final id = okOf(sent!).id;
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
    final sticker = okOf(made);
    final m = ana.queue.enqueueSticker(chat, sticker);
    await ana.drained(chat);
    final row = await bare(m.id);
    expect(jsonEncode(row), isNot(contains(sticker)));
    final got = await ben.read(chat, m.id);
    expect(got.stickerId, sticker);
    final bytes = await ben.c
        .read(chatRepositoryProvider)
        .attachmentBytes(got.attachmentPath!);
    expect(okOf(bytes), webp);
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
    okOf(await SupabaseKeyDirectory(ben.client).setLockLevel(1));
    addTearDown(
      () => SupabaseKeyDirectory(ben.client).setLockLevel(myLockLevel),
    );
    final sent = await ana.c
        .read(lockedSenderProvider)
        .sendPhoto(
          chat,
          PickedImage(bytes: photo, contentType: 'image/png', extension: 'png'),
        );
    expect((sent! as Err<Message>).failure, isA<PeerAppOldFailure>());
  });

  test('a new app cannot put a readable photo into the locked chat', () async {
    final r = await SupabaseChatRepository(ana.client).sendImage(
      conversationId: chat,
      image: PickedImage(
        bytes: photo,
        contentType: 'image/png',
        extension: 'png',
      ),
    );
    expect(r, isA<Err<Message>>());
  });
}

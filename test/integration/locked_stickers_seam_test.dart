@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/sticker_repository.dart';

import '../support/locked_phone.dart';
import '../support/reach.dart';

/// Stickers and sticker albums of a locked chat between two real phones over
/// the real server: ben keeps and passes on a sticker ana sent, and opens an
/// album she shared; dan, who is in no chat with that card, may do neither.
/// The apps are those of test/support/locked_phone.dart; the accounts are others,
/// because one phone may ask for another's keys only a few times an hour.
T _ok<T>(Result<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final failure) => fail('$failure'),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late App ana, ben, dan;
  late String chat, group;
  late String sticker; // ana's
  // A new picture every run: a copy kept from an earlier run proves nothing.
  final webp = Uint8List.fromList([
    ...utf8.encode('RIFF'), 0, 0, 0, 0, ...utf8.encode('WEBPVP8 '), //
    ...utf8.encode('$mark ${DateTime.now().microsecondsSinceEpoch}'),
  ]);

  StickerRepository stickers(App a) => a.c.read(stickerRepositoryProvider);

  Future<void> clear(App a) async {
    for (final x in _ok(await stickers(a).albums())) {
      _ok(await stickers(a).deleteAlbum(x.id));
    }
    for (final f in _ok(await stickers(a).favourites())) {
      _ok(await stickers(a).removeFavourite(f));
    }
  }

  setUpAll(() async {
    ana = await App.start('lr-ana@mail.test');
    ben = await App.start('lr-ben@mail.test');
    dan = await App.start('es-dan@mail.test');
    await findByTag(ana.client, [ben.client, dan.client]);
    final repo = SupabaseChatRepository(ana.client);
    chat = _ok(await repo.startDirectConversation(ben.id));
    group = _ok(
      await repo.startGroupConversation(
        title: 'Stickers',
        memberIds: [ben.id, dan.id],
      ),
    );
    await clear(ana);
    await clear(ben);
    sticker = _ok(await stickers(ana).create(webp));
  });
  tearDownAll(() async {
    await clear(ana);
    await clear(ben);
    await ana.close();
    await ben.close();
    await dan.close();
  });

  Future<Message> receivedSticker() async {
    final m = ana.queue.enqueueSticker(chat, sticker);
    await ana.drained(chat);
    return ben.read(chat, m.id);
  }

  test('ben adds the sticker to his favourites and to an album: one copy of '
      'his own, and the server is never asked for ana\'s', () async {
    final got = await receivedSticker();
    expect(got.stickerId, sticker);
    final library = ben.c.read(stickerLibraryProvider.notifier);
    expect(await library.addFavouriteOf(got), isNull);
    final own = _ok(await stickers(ben).favourites()).single;
    expect(own, isNot(sticker));
    expect(_ok(await stickers(ben).image(own)), webp);

    final album = _ok(await stickers(ben).createAlbum('Mine'));
    await library.refresh();
    expect(await library.addToAlbumOf(album, got), isNull);
    expect(_ok(await stickers(ben).albumStickers(album)), [own]);

    expect(ben.wire.holds(utf8.encode(sticker)), isFalse);
    // Asking for it by id is refused, as before.
    expect(await stickers(ben).image(sticker), isA<Err<Uint8List>>());
  });

  test('ben passes it on: locked, to ana and to a group', () async {
    final got = await receivedSticker();
    ben.c.read(openConversationProvider.notifier).open(chat);
    ben.c.listen(messagesProvider, (_, _) {});
    await ben.c.read(messagesProvider.future);
    _ok(
      await ben.c.read(messagesProvider.notifier).forward(got, [chat, group]),
    );
    Message newest(List<Message> all) =>
        (all..sort((a, b) => a.createdAt.compareTo(b.createdAt))).lastWhere(
          (m) => m.stickerId != null,
        );

    final back = newest(
      _ok(await ana.c.read(chatRepositoryProvider).messages(chat)),
    );
    expect(back.senderId, ben.id);
    expect(back.forwarded, isTrue);
    expect(
      _ok(
        await ana.c
            .read(chatRepositoryProvider)
            .attachmentBytes(back.attachmentPath!),
      ),
      webp,
    );

    // The group is locked too: dan reads it once ben's key is in.
    late List<Message> read;
    for (var i = 0; i < 50; i++) {
      read = _ok(await dan.c.read(chatRepositoryProvider).messages(group));
      if (read.any((m) => m.stickerId != null)) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final inGroup = newest(read);
    expect(inGroup.senderId, ben.id);
    expect(
      _ok(
        await dan.c
            .read(chatRepositoryProvider)
            .attachmentBytes(inGroup.attachmentPath!),
      ),
      webp,
    );
    expect(dan.wire.holds(utf8.encode(sticker)), isFalse);
  });

  test('an album card: ben opens and adds it, dan may not, and it closes when '
      'the card is deleted', () async {
    final album = _ok(await stickers(ana).createAlbum('$mark Cats'));
    _ok(await stickers(ana).addToAlbum(album, sticker));
    expect(await stickers(ben).albumStickers(album), isA<Err<List<String>>>());

    ana.c.read(openConversationProvider.notifier).open(chat);
    ana.c.listen(messagesProvider, (_, _) {});
    await ana.c.read(messagesProvider.future);
    final sent = ana.queue.enqueueStickerAlbum(chat, album, '$mark Cats');
    await ana.drained(chat);

    final row = await dan.client
        .from('messages')
        .select()
        .eq('id', sent.id)
        .maybeSingle();
    expect(row, isNull, reason: 'dan is not in that chat');
    final bens = await ben.client
        .from('messages')
        .select()
        .eq('id', sent.id)
        .single();
    expect(jsonEncode(bens), isNot(contains(album)));
    expect(jsonEncode(bens), isNot(contains(mark)));

    final card = await ben.read(chat, sent.id);
    expect(card.albumCard, isTrue);
    expect(card.albumId, album);
    expect(card.body, '$mark Cats');
    expect(_ok(await stickers(ben).albumStickers(album)), [sticker]);
    expect(_ok(await stickers(ben).image(sticker)), webp);
    final library = ben.c.read(stickerLibraryProvider.notifier);
    expect(await library.addSharedAlbum(album), isNull);
    expect(
      _ok(await stickers(ben).albums()).map((a) => a.name),
      contains('$mark Cats'),
    );

    for (final refused in [
      await stickers(dan).albumStickers(album),
      await stickers(dan).addSharedAlbum(album),
      await stickers(dan).openAlbumTo(chat, album),
      await stickers(ben).openAlbumTo(chat, album),
    ]) {
      expect(refused, isA<Err<Object?>>());
    }
    // A locked group is a chat like that one: its members may open it.
    _ok(await stickers(ana).openAlbumTo(group, album));
    expect(_ok(await stickers(dan).albumStickers(album)), [sticker]);
    _ok(await stickers(ana).closeAlbumTo(group, album));
    expect(await stickers(dan).albumStickers(album), isA<Err<List<String>>>());

    final mine = ana.c
        .read(messagesProvider)
        .value!
        .firstWhere((m) => m.id == sent.id);
    _ok(await ana.c.read(messagesProvider.notifier).deleteForEveryone(mine));
    for (var i = 0; i < 50; i++) {
      if (await stickers(ben).albumStickers(album) is Err) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await stickers(ben).albumStickers(album), isA<Err<List<String>>>());
    expect(
      _ok(await stickers(ben).albums()).map((a) => a.name),
      contains('$mark Cats'),
      reason: 'what he added is his',
    );
  });

  test('a photo\'s small copy opens on the other phone, and a caption edited '
      'later arrives without losing the photo', () async {
    final photo = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    _ok(
      await ana.queue.enqueuePhotos(chat, [
        PickedImage(bytes: photo, contentType: 'image/png', extension: 'png'),
      ]),
    );
    final id = ana.c.read(sendQueueProvider)[chat]!.single.id;
    await ana.drained(chat);
    final got = await ben.read(chat, id);
    final small = await ben.c.read(
      attachmentThumbProvider(got.attachmentPath!).future,
    );
    expect(small, isNotEmpty);
    final media = _ok(
      await ben.c.read(chatRepositoryProvider).sharedMedia(chat),
    );
    expect(media.map((m) => m.id), contains(id));
    expect(media.where((m) => m.stickerId != null), isEmpty);

    ana.c.read(openConversationProvider.notifier).open(chat);
    ana.c.listen(messagesProvider, (_, _) {});
    final sent = (await ana.c.read(messagesProvider.future))
        .firstWhere((m) => m.id == id);
    _ok(
      await ana.c
          .read(messagesProvider.notifier)
          .editMessage(sent, '$mark later'),
    );
    expect(ana.wire.holds(utf8.encode('$mark later')), isFalse);
    final again = await ben.read(chat, id);
    expect(again.body, '$mark later');
    expect(again.isPhoto, isTrue);
    expect(again.attachmentPath, got.attachmentPath);
    expect(ben.wire.urls.join(), isNot(contains('%23k')));
    expect(ben.wire.urls.join(), isNot(contains('#k')));
  });
}

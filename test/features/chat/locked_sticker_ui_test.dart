// A sticker of a locked message in the real chat screen: it is drawn from the
// message's own file, never as a photo and never by asking the server for the
// sender's sticker; keeping it makes a sticker of this member's own.
// Fakes only at the repository boundary.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/locked_sender.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/sticker.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/chat_launcher.dart';
import '../../support/fakes.dart';
import '../../support/sticker_fakes.dart';

Finder k(String key) => find.byKey(ValueKey(key));

final _key = '${'K' * 43}=';
String pathOf(String id) => 'c1/$id.bin#k=$_key';

/// What a sticker's file starts with, then [n].
Uint8List webp(int n, {int length = 64}) => Uint8List.fromList([
  ...'RIFF0000WEBP'.codeUnits,
  ...List.filled(length - 12, n),
]);

Message locked(
  String id, {
  String sticker = 'theirs',
  String from = 'u2',
  bool file = true,
  String? replyTo,
}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: from,
  body: '',
  createdAt: DateTime.now(),
  stickerId: sticker,
  replyTo: replyTo,
  attachmentPath: file ? pathOf(id) : null,
  sealed: 'hash',
);

class World {
  World({StickerRepoFake? stickers}) : stickers = stickers ?? StickerRepoFake();
  final StickerRepoFake stickers;
  late final chat = ChatFake(self: me.userId)
    ..roster['c1'] = [me, bob]
    ..membersResult = const Ok([bob])
    ..conversationsResult = const Ok([
      Conversation(id: 'c1', title: 'Bob', other: bob),
      Conversation(id: 'c2', title: 'Work', other: cem),
    ]);
  late final ProviderContainer c;

  /// Stores the file of [id].
  void holds(String id, Uint8List bytes) {
    chat.storedObjects.add(pathOf(id));
    chat.objectBytes[pathOf(id)] = bytes;
  }

  Future<void> open(WidgetTester t, List<Message> messages) async {
    chat.history['c1'] = messages;
    c = await pumpLauncher(
      t,
      (context, ref) => openConversation(context, ref, 'c1', title: 'Bob'),
      chat: chat,
      overrides: [
        stickerRepositoryProvider.overrideWithValue(stickers),
        recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
      ],
    );
    await t.pumpAndSettle();
  }

  StickerLibraryController get library =>
      c.read(stickerLibraryProvider.notifier);
}

/// Every key on screen: none may hold the file's key.
void noKeyInKeys(WidgetTester t) {
  for (final w in t.allWidgets) {
    final key = w.key;
    if (key is ValueKey) {
      expect('${key.value}', isNot(contains(_key)), reason: '$key');
    }
  }
}

Future<void> noticesGone(WidgetTester t) async {
  await t.pump(const Duration(seconds: 3));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('it is drawn from the message\'s file, as a sticker and not as a '
      'photo', (t) async {
    final w = World()..holds('m1', pngBytes);
    await w.open(t, [locked('m1')]);

    expect(k('sticker-image-theirs'), findsOneWidget);
    final image = t.widget<Image>(k('sticker-image-theirs')).image;
    expect((image as MemoryImage).bytes, pngBytes);
    expect(k('attachment-c1/m1.bin'), findsNothing, reason: 'the photo box');
    expect(w.chat.bytesRequests, [pathOf('m1')]);
    expect(w.chat.thumbRequests, isEmpty);
    expect(w.chat.previewCalls.expand((e) => e), isEmpty);
    noKeyInKeys(t);
  });

  testWidgets('one of the app needs no file; one whose file is missing shows '
      'as not available, and the server is not asked for it', (t) async {
    final w = World(stickers: StickerRepoFake(images: {'theirs': pngBytes}));
    await w.open(t, [
      locked('m1', sticker: starterStickerIds.first, file: false),
      locked('m2', file: false),
    ]);

    expect(k('sticker-image-theirs'), findsNothing);
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(w.chat.bytesRequests, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('a reply to it quotes a sticker', (t) async {
    final w = World()..holds('m1', pngBytes);
    await w.open(t, [
      locked('m1'),
      Message(
        id: 'm2',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'look',
        createdAt: DateTime.now(),
        replyTo: 'm1',
      ),
    ]);
    expect(
      find.descendant(
        of: k('message-m2'),
        matching: find.textContaining('Sticker'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: k('message-m2'),
        matching: find.textContaining('Photo'),
      ),
      findsNothing,
    );
  });

  testWidgets('Add to favorites on the tapped sticker makes my own copy', (
    t,
  ) async {
    final w = World()..holds('m1', webp(1));
    await w.open(t, [locked('m1')]);
    await t.tap(k('sticker-m1'));
    await t.pumpAndSettle();
    await t.tap(k('menu-sticker-favourite'));
    await t.pumpAndSettle();

    expect(find.text('Added to favorites'), findsOneWidget);
    final own = w.stickers.made.keys.single;
    expect(w.stickers.made[own], webp(1));
    expect(w.stickers.favs, [own]);
    expect(w.stickers.calls.join(), isNot(contains('theirs')));
    t.takeException(); // these bytes are no real picture
    await noticesGone(t);
  });

  testWidgets('twice, and into an album too: one copy', (t) async {
    final w = World()..holds('m1', webp(1));
    final album = switch (await w.stickers.createAlbum('Cats')) {
      Ok(:final value) => value,
      _ => fail('no album'),
    };
    await w.open(t, [locked('m1')]);
    t.takeException();

    expect(await w.library.addFavouriteOf(locked('m1')), isNull);
    expect(await w.library.addFavouriteOf(locked('m1')), isNull);
    expect(await w.library.addToAlbumOf(album, locked('m1')), isNull);

    final own = w.stickers.made.keys.single;
    expect(w.stickers.favs, [own]);
    expect(w.stickers.albumList.single.stickerIds, [own]);
  });

  testWidgets('nothing is made when it could not be kept', (t) async {
    final full = StickerRepoFake()
      ..favs.addAll([for (var i = 0; i < maxFavouriteStickers; i++) 'f$i']);
    final w = World(stickers: full)
      ..holds('m1', webp(1))
      ..holds('m2', pngBytes)
      ..holds('m3', webp(3, length: 102401));
    await w.open(t, [locked('m1')]);
    t.takeException();

    expect(
      await w.library.addFavouriteOf(locked('m1')),
      isA<StickerLimitFailure>(),
    );
    full.favs.clear();
    await w.library.refresh();
    // What another phone put in the file is only its word.
    expect(
      await w.library.addFavouriteOf(locked('m2')),
      isA<StickerMakeFailure>(),
      reason: 'not a sticker picture',
    );
    expect(
      await w.library.addFavouriteOf(locked('m3')),
      isA<StickerMakeFailure>(),
      reason: 'too large',
    );
    expect(
      await w.library.addFavouriteOf(locked('m9')),
      isA<DeniedFailure>(),
      reason: 'the file is gone',
    );
    expect(full.made, isEmpty);
    expect(full.favs, isEmpty);
  });

  testWidgets('a message that claims the id of one of my stickers over another '
      'picture gives its picture, not mine', (t) async {
    final stickers = StickerRepoFake(images: {'mine': webp(7)})
      ..favs.add('mine');
    final w = World(stickers: stickers)
      ..holds('m1', webp(7))
      ..holds('m2', webp(8));
    await w.open(t, [locked('m1', sticker: 'mine')]);
    t.takeException();

    final same = await w.library.ownSticker(locked('m1', sticker: 'mine'));
    expect((same as Ok<String>).value, 'mine');
    expect(stickers.made, isEmpty);
    final other = await w.library.ownSticker(locked('m2', sticker: 'mine'));
    expect((other as Ok<String>).value, isNot('mine'));
    expect(stickers.made.values.single, webp(8));
  });

  testWidgets('a sticker of a plain message is still kept by its own id', (
    t,
  ) async {
    final w = World(stickers: StickerRepoFake(images: {'s1': pngBytes}));
    final plain = Message(
      id: 'p1',
      conversationId: 'c1',
      senderId: 'u2',
      body: '',
      createdAt: DateTime.now(),
      stickerId: 's1',
    );
    await w.open(t, [plain]);
    expect(k('sticker-image-s1'), findsOneWidget);
    expect(await w.library.addFavouriteOf(plain), isNull);
    expect(w.stickers.favs, ['s1']);
    expect(w.stickers.made, isEmpty);
  });

  testWidgets('forwarded to an ordinary chat it goes as my own sticker', (
    t,
  ) async {
    final w = World()..holds('m1', webp(1));
    await w.open(t, [locked('m1')]);
    t.takeException();
    final copy = Message(
      id: 'n1',
      conversationId: 'g1',
      senderId: me.userId,
      body: '',
      createdAt: DateTime.now(),
      stickerId: 'theirs',
      forwarded: true,
    );
    final sending = w.c
        .read(lockedSenderProvider)
        .sendOpened(locked('m1'), copy);
    await t.pumpAndSettle();
    final send = w.stickers.sends.single;
    expect(send.stickerId, w.stickers.made.keys.single);
    expect(send.conversationId, 'g1');
    expect(send.forwarded, isTrue);
    w.stickers.ok(0);
    expect(await sending, isA<Ok<void>>());
  });

  testWidgets('album card: opens and adds from the card', (t) async {
    final w = World(
      stickers: StickerRepoFake(
        shared: {
          'al': ['a1', 'a2'],
        },
        images: {'a1': pngBytes, 'a2': pngBytes},
      ),
    );
    await w.open(t, [
      Message(
        id: 'm1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'Cats',
        createdAt: DateTime.now(),
        albumCard: true,
        albumId: 'al',
        sealed: 'hash',
      ),
    ]);
    expect(k('sticker-image-a1'), findsOneWidget);
    await t.tap(k('album-add-m1'));
    await t.pumpAndSettle();
    expect(w.stickers.albumList.single.stickerIds, ['a1', 'a2']);
    await noticesGone(t);
  });
}

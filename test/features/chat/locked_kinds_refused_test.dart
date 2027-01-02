// Every kind of message to a person whose app is too old, or who has no keys
// now: nothing leaves the phone, the member reads why, and the same thing
// goes out locked once the other side is ready. Then the album card, which is
// opened to its one chat before it is sent and closed when it is deleted.
// Wired as production mounts it (see encrypted_send_controller_test.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_contact.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/sticker.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/file_fakes.dart' show DeviceFilesFake;
import '../../support/memory_send_queue_store.dart';
import '../../support/sticker_fakes.dart';
import 'encrypted_send_controller_test.dart' hide main;

const tooOld =
    "Not sent. This person's SIS is too old to open this kind of message. "
    'Send it again after they update SIS.';
const noKeys =
    "Not sent. This person can't receive locked messages right now. "
    'Try again after they open SIS.';

ClaimedKeys oldKeys() => const ClaimedKeys(
  identityKey: 'idk-bob',
  signingKey: 'sign-idk-bob',
  deviceSignature: 'sig-idk-bob',
  oneTimeKey: '',
  isFallback: false,
  lockLevel: lockLevelTexts,
);

PickedFile picked(String name, String mime, {int? ms}) => PickedFile(
  id: randomMessageId(),
  path: '/tmp/$name',
  name: name,
  mime: mime,
  size: 9,
  durationMs: ms,
);

/// Sends each kind the way its screen does; answers the failure a call
/// itself reports (the queue reports through the draft).
final kinds = <String, Future<Failure?> Function(App a)>{
  'photo': (a) async {
    await a.q.enqueuePhotos('c1', [
      PickedImage(bytes: pngBytes, contentType: 'image/png', extension: 'png'),
    ], body: 'my caption');
    return null;
  },
  'document': (a) async {
    a.q.enqueueFile('c1', picked('plan.pdf', 'application/pdf'));
    return null;
  },
  'voice note': (a) async {
    a.q.enqueueFile('c1', picked('voice.m4a', voiceMime, ms: 4000));
    return null;
  },
  'video': (a) async {
    a.q.enqueueFile('c1', picked('clip.mp4', videoMime, ms: 4000));
    return null;
  },
  'place': (a) async {
    a.q.enqueueLocation(
      'c1',
      SharedLocation.clean(lat: 1, lng: 2, name: 'n', address: 'a'),
    );
    return null;
  },
  'sticker of the app': (a) async {
    a.q.enqueueSticker('c1', starterStickerIds.first);
    return null;
  },
  'own sticker': (a) async {
    a.q.enqueueSticker('c1', 's1');
    return null;
  },
  'album card': (a) async {
    a.q.enqueueStickerAlbum('c1', 'album-1', 'Cats');
    return null;
  },
  'contact': (a) async => switch (await a.c
      .read(messagesProvider.notifier)
      .sendContact(SharedContact.clean('Ali', '+90 555 000 00 00'))) {
    Err(:final failure) => failure,
    Ok() => null,
  },
  'forwarded photo': (a) async =>
      switch (await a.c.read(messagesProvider.notifier).forward(
        Message(
          id: 'p1',
          conversationId: 'g1',
          senderId: 'u2',
          body: '',
          createdAt: DateTime.now(),
          attachmentPath: 'g1/p1.png',
        ),
        ['c1'],
      )) {
        Err(:final failure) => failure,
        Ok() => null,
      },
};

Future<(App, StickerRepoFake)> start(WidgetTester t) async {
  final stickers = StickerRepoFake(images: {'s1': pngBytes});
  await stickers.createAlbum('Cats');
  await stickers.addToAlbum('album-1', 's1');
  final dir = Directory.systemTemp.createTempSync('refused-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final a = App(
    MemorySendQueueStore(),
    extra: [
      deviceFilesProvider.overrideWithValue(
        DeviceFilesFake(onDisk: true, root: dir.path),
      ),
      stickerRepositoryProvider.overrideWithValue(stickers),
      recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
    ],
  );
  a.chat.storedObjects.add('g1/p1.png');
  await hop(t);
  await a.open(t, 'c1');
  return (a, stickers);
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await hop(t);
    await t.pump(const Duration(seconds: 1));
  }
}

void main() {
  for (final MapEntry(key: kind, value: send) in kinds.entries) {
    testWidgets('$kind: refused with the reason, then sent', (t) async {
      final (a, stickers) = await start(t);
      final drafts = a.c.read(draftsProvider.notifier);
      for (final (answer, words) in [
        (Ok<ClaimedKeys?>(oldKeys()), tooOld),
        (const Ok<ClaimedKeys?>(null), noKeys),
      ]) {
        a.dir.identityAnswer = answer;
        final told = send(a);
        await settle(t);
        final failure = await told ?? drafts.consumeFailure('c1');
        expect(failure?.message, words);
        expect(a.queued('c1'), isEmpty, reason: 'it does not stay in line');
        expect(
          a.shown().where((m) => m.sending),
          isEmpty,
          reason: 'nor on screen as if it were going',
        );
        if (kind == 'photo') {
          expect(drafts.draftFor('c1').text, contains('my caption'));
        }
      }
      expect(a.enc.sends, isEmpty);
      expect(a.files.uploads, isEmpty);
      expect(stickers.sends, isEmpty);
      expect(stickers.opened, isEmpty);
      expect(a.chat.sent, isEmpty);
      expect(a.chat.forwarded, isEmpty);

      a.dir.identityAnswer = Ok(keysOf('idk-bob'));
      final told = send(a);
      await settle(t);
      expect(await told ?? drafts.consumeFailure('c1'), isNull);
      expect(a.enc.sends, hasLength(1));
      expect(a.queued('c1'), isEmpty);
      expect(stickers.sends, isEmpty, reason: 'never the open way');
      a.c.dispose();
      await t.pump(const Duration(minutes: 3));
    });
  }

  testWidgets('a caption edited later keeps the photo: the new envelope still '
      'names its file and key', (t) async {
    final (a, _) = await start(t);
    final told = kinds['photo']!(a);
    await settle(t);
    expect(await told, isNull);
    final photo = a.shown().singleWhere((m) => m.isPhoto);
    final before = envelopeOf(a.engine!.encrypts.last);
    final edited = a.c
        .read(messagesProvider.notifier)
        .editMessage(photo, 'better words');
    await settle(t);
    expect(await edited, isA<Ok<Message>>());

    expect(a.chat.edits, isEmpty, reason: 'nothing readable');
    expect(a.enc.edits, hasLength(1));
    final after = envelopeOf(a.engine!.encrypts.last);
    expect(jsonEncode(after), contains('better words'));
    expect(jsonEncode(after), isNot(contains('my caption')));
    final key = AttachmentRef.parse(photo.attachmentPath!).key!;
    expect(jsonEncode(before), contains(key));
    expect(jsonEncode(after), contains(key));
    expect(after.keys, unorderedEquals([...before.keys, 'e']));
    final shown = a.shown().singleWhere((m) => m.id == photo.id);
    expect(shown.body, 'better words');
    expect(shown.isPhoto, isTrue);
    expect(shown.attachmentPath, photo.attachmentPath);
    a.c.dispose();
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('the album is opened to the chat before its card is sent; a '
      'refusal stops the card', (t) async {
    final (a, stickers) = await start(t);
    stickers.failNext = const DeniedFailure();
    a.q.enqueueStickerAlbum('c1', 'album-1', 'Cats');
    await settle(t);
    expect(a.enc.sends, isEmpty);
    expect(
      a.c.read(draftsProvider.notifier).consumeFailure('c1'),
      isA<DeniedFailure>(),
    );
    a.q.enqueueStickerAlbum('c1', 'album-1', 'Cats');
    await settle(t);
    expect(stickers.opened, {'c1 album-1'});
    expect(a.enc.sends, hasLength(1));
    a.c.dispose();
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('deleting the last card of an album closes it; while another '
      'card stands it stays open', (t) async {
    final (a, stickers) = await start(t);
    for (var i = 0; i < 2; i++) {
      a.q.enqueueStickerAlbum('c1', 'album-1', 'Cats');
      await settle(t);
    }
    final cards = a.shown().where((m) => m.albumCard).toList();
    expect(cards, hasLength(2));
    a.chat.deleteForEveryoneResult = const Ok(null);
    final messages = a.c.read(messagesProvider.notifier);
    await messages.deleteForEveryone(cards.first);
    await settle(t);
    expect(stickers.opened, {'c1 album-1'});
    await messages.deleteForEveryone(cards.last);
    await settle(t);
    expect(stickers.opened, isEmpty);
    a.c.dispose();
    await t.pump(const Duration(minutes: 3));
  });

  test('both languages say it was not sent and what to wait for', () {
    final tr = lookupAppLocalizations(const Locale('tr'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(en.failPeerAppOld, tooOld);
    expect(en.failPeerKeysMissing, noKeys);
    for (final text in [tr.failPeerAppOld, tr.failPeerKeysMissing]) {
      expect(text, startsWith('Gönderilmedi. Bu kişi'));
      expect(text, contains('tekrar'));
    }
  });
}

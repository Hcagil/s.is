import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/file_fakes.dart';
import '../../support/reaction_fakes.dart';
import '../../support/stays_private_rig.dart';

/// Nothing at all reached the server: not plain, not locked.
void expectNothingOut(Rig a) {
  expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
  expect(a.enc.sends, isEmpty, reason: 'sent under the new account');
  expect(a.enc.edits, isEmpty);
}

Future<void> wait(WidgetTester t) async {
  await hop(t);
  await t.pump(const Duration(seconds: 10));
  await hop(t);
}

void main() {
  testWidgets(
    'account switched while the mark is read, send, private=true: nothing goes out',
    (WidgetTester t) async {
      final mark = Mark(private: true);
      final a = Rig(
        mark: mark,
        answer: (r) => r.dir.identityAnswer = const Ok(null),
      );
      var switched = false;
      await hop(t);
      mark.onAsk = () {
        if (!switched) {
          switched = true;
          a.switchAccount();
        }
      };
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expectNothingOut(a);
      await settle(t, a);
    },
  );

  testWidgets(
    'account switched while the mark is read, send, private=false: nothing goes out',
    (WidgetTester t) async {
      final mark = Mark(private: false);
      final a = Rig(
        mark: mark,
        answer: (r) => r.dir.identityAnswer = const Ok(null),
      );
      var switched = false;
      await hop(t);
      mark.onAsk = () {
        if (!switched) {
          switched = true;
          a.switchAccount();
        }
      };
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expectNothingOut(a);
      await settle(t, a);
    },
  );

  testWidgets(
    'account switched while the mark is read, forward, private=true: nothing goes out',
    (WidgetTester t) async {
      final mark = Mark(private: true);
      final a = Rig(
        mark: mark,
        answer: (r) => r.dir.identityAnswer = const Ok(null),
      );
      final source = Message(
        id: 'src1',
        conversationId: 'g1',
        senderId: 'u2',
        body: 'see you there',
        createdAt: DateTime(2026, 10, 19),
      );
      a.chat.history['g1'] = [source];
      await hop(t);
      await a.open(t, 'g1');
      var switched = false;
      mark.onAsk = () {
        if (!switched) {
          switched = true;
          a.switchAccount();
        }
      };
      final f = a.c.read(messagesProvider.notifier).forward(source, ['c1']);
      await wait(t);
      await f;
      expect(switched, isTrue, reason: 'setup');
      expectNothingOut(a);
      await settle(t, a);
    },
  );

  testWidgets(
    'account switched while the mark is read, forward, private=false: nothing goes out',
    (WidgetTester t) async {
      final mark = Mark(private: false);
      final a = Rig(
        mark: mark,
        answer: (r) => r.dir.identityAnswer = const Ok(null),
      );
      final source = Message(
        id: 'src1',
        conversationId: 'g1',
        senderId: 'u2',
        body: 'see you there',
        createdAt: DateTime(2026, 10, 19),
      );
      a.chat.history['g1'] = [source];
      await hop(t);
      await a.open(t, 'g1');
      var switched = false;
      mark.onAsk = () {
        if (!switched) {
          switched = true;
          a.switchAccount();
        }
      };
      final f = a.c.read(messagesProvider.notifier).forward(source, ['c1']);
      await wait(t);
      await f;
      expect(switched, isTrue, reason: 'setup');
      expectNothingOut(a);
      await settle(t, a);
    },
  );

  testWidgets(
    'account switched while the saved bytes are read: nothing goes out',
    (WidgetTester t) async {
      final queue = HookQueue();
      final mark = Mark(private: false);
      final a = Rig(queue: queue, mark: mark);
      a.enc.sendAnswers.add(const Err(offline));
      await hop(t);
      a.q.enqueue('c1', body: 'once');
      await hop(t);
      expect(a.enc.sends, hasLength(1), reason: 'setup: bytes saved');
      a.c.dispose();
      await t.pump(const Duration(seconds: 30));
      var switched = false;
      late final Rig b;
      queue.onCipher = () {
        if (!switched) {
          switched = true;
          b.switchAccount();
        }
      };
      b = Rig(queue: queue, mark: mark);
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expectNothingOut(b);
      await settle(t, b);
    },
  );

  testWidgets(
    'only a reaction was ever locked here, then a text: not in plain',
    (WidgetTester t) async {
      final mark = Mark(private: false);
      final reactions = ReactionFake();
      final a = Rig(
        mark: mark,
        extra: [reactionRepositoryProvider.overrideWithValue(reactions)],
      );
      a.chat.history['c1'] = [
        Message(
          id: 'm1',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'hi',
          createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
      ];
      await hop(t);
      await a.open(t, 'c1');
      a.c.listen(reactionsProvider, (_, _) {});
      await hop(t);
      final f = a.c.read(reactionsProvider.notifier).react('m1', '👍');
      await wait(t);
      await f;
      expect(
        reactions.lockedCalls,
        hasLength(1),
        reason: 'setup: the reaction went out locked',
      );
      a.dir.identityAnswer = const Ok(null);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
      await settle(t, a);
    },
  );

  testWidgets(
    'group, the mark cannot be read: the text waits, then goes out once',
    (WidgetTester t) async {
      final mark = Mark(private: false)..broken = true;
      final a = Rig(mark: mark);
      await hop(t);
      final m = a.q.enqueue('g1', body: 'hi all');
      await wait(t);
      expect(a.plain, isEmpty);
      expect(a.queued('g1'), [m.id]);
      mark.broken = false;
      await t.pump(const Duration(seconds: 60));
      await hop(t);
      expect(a.chat.sent.single.body, 'hi all');
      expect(a.enc.sends, isEmpty);
      expect(a.queued('g1'), isEmpty);
      await settle(t, a);
    },
  );

  testWidgets(
    'a refused text, then a photo in the same chat: the photo is refused too, never plain and never stuck behind it',
    (WidgetTester t) async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final a = Rig(
        answer: (r) => r.dir.identityAnswer = const Ok(null),
        extra: [
          deviceFilesProvider.overrideWithValue(
            DeviceFilesFake(onDisk: true, root: dir.path),
          ),
        ],
      );
      await hop(t);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      a.q.enqueuePhotos('c1', [
        PickedImage(
          bytes: Uint8List.fromList([1, 2, 3]),
          contentType: 'image/png',
          extension: 'png',
        ),
      ]);
      for (var i = 0; i < 20 && a.queued('c1').isNotEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await hop(t);
      }
      expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
      expect(a.chat.sentImages, isEmpty, reason: 'a photo went out readable');
      expect(a.queued('c1'), isEmpty, reason: 'the line is stuck');
      expect(a.draft('c1'), 'secret plan');
      expect(a.notice('c1'), isNotNull);
      await settle(t, a);
    },
  );
}

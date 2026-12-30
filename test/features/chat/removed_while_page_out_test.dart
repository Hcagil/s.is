@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/store_spy.dart';
import 'data/store/store_harness.dart';

const chatC2 = Conversation(id: 'c2', other: bora);

Message msgAt(
  String id,
  String conv,
  String body,
  int day, {
  MessageDeletion? deletion,
}) => Message(
  id: id,
  conversationId: conv,
  senderId: 'u2',
  body: body,
  createdAt: DateTime.utc(2026, 1, day),
  deletion: deletion,
);

class _LockAfterSave extends SpyStore {
  _LockAfterSave(super.inner);
  void Function()? afterSave;
  @override
  upsertAll(List<Message> messages, {DeleteStamp? askedAt}) async {
    final Future<dynamic> saving = super.upsertAll(messages, askedAt: askedAt);
    final dynamic kept = await saving;
    final hook = afterSave;
    if (hook != null && messages.any((m) => m.id == 'late-c2')) {
      afterSave = null;
      hook();
    }
    return kept;
  }
}

void main() {
  for (final how in ['delete for me', 'vanished']) {
    test(
      '$how while the page is out: the removed text is no preview and no unread',
      () async {
        final p = await startPhone();
        final kept = msgAt('kept', 'c1', 'kept words', 2);
        final gone = msgAt('gone', 'c1', 'gone words', 3);
        p.chat.history['c1'] = [...p.chat.history['c1']!, gone];
        await p.openC1();
        await p.c.read(conversationListProvider.notifier).refresh();
        await quiet();
        await p.c.read(storeSyncProvider).run();
        expect(
          await p.stored('c1'),
          contains('gone words'),
          reason: 'fixture: on the phone first',
        );
        p.chat.feed = [kept, gone];
        p.chat.history['c1'] = [...p.chat.history['c1']!, kept];
        p.chat.holdChanges = Completer<void>();
        final held = p.chat.holdChanges!;
        final before = p.chat.changesAsked;
        final f = p.c.read(storeSyncProvider).run();
        await until('changes asked', () => p.chat.changesAsked > before);
        if (how == 'delete for me') {
          await p.messages.hideForMe(gone);
        } else {
          p.chat.history['c1']!.removeWhere((m) => m.id == 'gone');
          p.chat.deliver(
            msgAt('gone', 'c1', '', 3, deletion: MessageDeletion.vanished),
          );
        }
        await quiet();
        expect(
          await p.stored('c1'),
          isNot(contains('gone words')),
          reason: 'fixture: removed before the page arrives',
        );
        p.open('g1');
        await quiet();

        held.complete();
        await f;
        await quiet();
        expect(
          await p.stored('c1'),
          isNot(contains('gone words')),
          reason: 'the removed message came back',
        );
        final c1 = p.c
            .read(conversationListProvider)
            .value!
            .firstWhere((c) => c.id == 'c1');
        if (how == 'delete for me') {
          expect(
            c1.lastMessage,
            'kept words',
            reason: 'control row of the same page is the preview',
          );
        } else {
          expect(c1.lastMessage ?? '', isNot(contains('gone words')));
        }
        expect(c1.unread, 1, reason: 'only the kept message counts');
      },
    );
  }

  for (final busy in [false, true]) {
    test(
      busy
          ? 'store busy after the page is saved: a deleted chat still gets no preview'
          : 'control: a deleted chat gets no preview, the other chat does',
      () async {
        final h = await StoreHarness.create();
        final key = await h.newKey();
        late _LockAfterSave spy;
        final p = Phone(
          h.dir,
          key,
          const [],
          (real) => spy = _LockAfterSave(real),
        );
        addTearDown(() => quit(p.c));

        // same steps as the deleted branch of preview_other_chat_moves_test
        p.chat.conversationsResult = const Ok([chatC1, chatC2, chatG1]);
        await p.openC1();
        await p.c.read(conversationListProvider.notifier).refresh();
        await quiet();
        await p.c.read(storeSyncProvider).run();
        p.c.listen(liveCatchUpProvider, (_, _) {});
        await quiet();
        p.chat.feed = [
          Message(
            id: 'late-c1',
            conversationId: 'c1',
            senderId: 'u2',
            body: 'gone words',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
          Message(
            id: 'late-c2',
            conversationId: 'c2',
            senderId: 'u2',
            body: 'hiker news',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
        ];
        p.chat.history['c2'] = [p.chat.feed[1]];
        p.chat.holdChanges = Completer<void>();
        final held = p.chat.holdChanges!;
        final before = p.chat.changesAsked;
        final page = p.chat.feed;
        p.c.read(resumeCatchUpProvider)();
        await until('changes asked', () => p.chat.changesAsked > before);
        p.open('g1');
        await quiet();
        await p.deleteC1();
        p.chat.history['c1'] = [];
        p.chat.conversationsResult = const Ok([chatC1, chatC2, chatG1]);
        await p.c.read(conversationListProvider.notifier).refresh();
        await quiet();

        // lock the store after the page is saved
        sql.Database? file;
        if (busy) {
          spy.afterSave = () {
            final db = sql.sqlite3.open(storeFileIn(h.dir).path);
            db.execute('PRAGMA key = "x\'$key\'";');
            db.select('SELECT count(*) FROM sqlite_master');
            db.execute('BEGIN EXCLUSIVE');
            file = db;
          };
        }

        held.complete();
        await Future<void>.delayed(const Duration(seconds: 12));
        if (busy) {
          expect(
            file,
            isNotNull,
            reason: 'fixture: the store was never locked',
          );
          file!.execute('ROLLBACK');
          file!.close();
        }
        p.chat.feed = [
          page[1],
        ]; // a retry: the server no longer sends the deleted chat's rows
        await quiet();

        await Future<void>.delayed(const Duration(seconds: 25));
        await quiet();

        final list = p.c.read(conversationListProvider).value!;
        expect(list.firstWhere((c) => c.id == 'c2').lastMessage, 'hiker news');
        expect(
          list.firstWhere((c) => c.id == 'c1').lastMessage ?? '',
          isNot(contains('gone words')),
        );
      },
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import 'unsent_draft_gone_test.dart' show bob, close, save, stored, wait;
import 'unsent_text_new_chat_test.dart' show HeldChat, fresh;

void main() {
  late Directory dir;
  late String key;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<Conversation> rows({bool withFresh = false}) => [
    Conversation(
      id: 'c1',
      other: bob,
      lastMessage: 'old two',
      lastMessageAt: DateTime.now().toUtc(),
      lastSenderId: 'ub',
    ),
    if (withFresh) fresh,
  ];

  ProviderContainer app(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(SisApp)));

  final hello = Message(
    id: 'n1',
    conversationId: 'c-new',
    senderId: 'uc',
    body: 'hello',
    createdAt: DateTime.now().toUtc(),
  );

  Future<HeldChat> run(WidgetTester t, {bool withFresh = false}) async {
    late HeldChat chat;
    await startApp(
      t,
      net: Net(),
      dir: dir,
      key: key,
      rows: rows(withFresh: withFresh),
      history: const [],
      chatOf: (net) => chat = HeldChat(net)
        ..history['c-new'] = [if (withFresh) hello]
        ..history['c1'] = [],
    );
    return chat;
  }

  sql.Database lock() {
    final file = sql.sqlite3.open('${dir.path}/sis_store.sqlite');
    file.execute("PRAGMA key = \"x'$key'\";");
    file.select('SELECT count(*) FROM sqlite_master');
    file.execute('BEGIN EXCLUSIVE');
    return file;
  }

  void unlock(sql.Database file) {
    file.execute('ROLLBACK');
    file.close();
  }

  Future<void> zero(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
  }

  testWidgets(
    'the store is busy at the read of the known ids, a text is saved in between: the older answer keeps it',
    (WidgetTester t) async {
      final chat = await run(t);
      await listStored(t);
      chat.holding = true;
      final file = lock();
      unawaited(
        app(t)
            .read(conversationListProvider.notifier)
            .refresh()
            .catchError((_) {}),
      );
      await zero(t);
      expect(chat.gates, hasLength(1), reason: 'setup: the older read is out');
      unlock(file);
      chat.conversationsResult = Ok(rows(withFresh: true));
      chat.deliver(hello);
      await zero(t);
      unawaited(
        app(t).read(draftStoreProvider).save('u1', 'c-new', 'words', null),
      );
      await zero(t);
      await t.pump(
        const Duration(seconds: 1),
      ); // the retry, if the store makes one
      chat.answer(chat.gates.take(1));
      await wait(t, 3);
      await hop(t);
      await hop(t);
      expect(
        await stored(t, 'c-new'),
        'words',
        reason:
            'the older answer must not remove a text saved after its question',
      );
      chat.holding = false;
      chat.answer(chat.gates);
      await wait(t, 2);
      await close(t);
      await run(t, withFresh: true);
      await listStored(t);
      expect(await stored(t, 'c-new'), 'words', reason: 'after the restart');
      await close(t);
    },
  );

  testWidgets(
    'busy at the question of three answers in a row, then free: the text of a gone chat goes, nothing stays',
    (WidgetTester t) async {
      final chat = await run(t, withFresh: true);
      await listStored(t);
      await save(t, 'c-new');
      chat.conversationsResult = Ok(rows()); // server no longer names c-new
      chat.holding = true;
      for (var i = 0; i < 3; i++) {
        final file = lock();
        unawaited(
          app(t)
              .read(conversationListProvider.notifier)
              .refresh()
              .catchError((_) {}),
        );
        await zero(t);
        unlock(file);
        await hop(t);
        chat.answer(chat.gates.skip(i).take(1));
        await wait(t, 2);
        await hop(t);
      }
      chat.holding = false;
      chat.answer(chat.gates);
      unawaited(
        app(t)
            .read(conversationListProvider.notifier)
            .refresh()
            .catchError((_) {}),
      );
      await until(
        t,
        'the removal of the text',
        () async =>
            await app(t).read(draftStoreProvider).load('u1', 'c-new') == null,
      );
      await close(t);
    },
  );
}

// Which unsent texts an answer to a list read may delete: only those of chats
// known when it was asked. Real encrypted store; a restart is a second app.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import 'unsent_draft_gone_test.dart'
    show HidingChat, bob, byKey, close, save, stored, wait;

const cara = Member(userId: 'uc', displayName: 'Cara Lee');
const fresh = Conversation(id: 'c-new', other: cara);

/// Every list read made while [holding] waits for its own gate, and answers
/// what the server held when it was asked.
class HeldChat extends HidingChat {
  HeldChat(Net net) : super(net, {});
  bool holding = false;
  final gates = <Completer<void>>[];

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final gate = holding ? Completer<void>() : null;
    if (gate != null) gates.add(gate);
    final answer = await super.conversations();
    if (gate != null) await gate.future;
    return answer;
  }

  void answer(Iterable<Completer<void>> held) {
    for (final gate in held) {
      if (!gate.isCompleted) gate.complete();
    }
  }
}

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

  Future<HeldChat> run(
    WidgetTester t, {
    bool withFresh = false,
    bool holding = false,
  }) async {
    late HeldChat chat;
    await startApp(
      t,
      net: Net(),
      dir: dir,
      key: key,
      rows: rows(withFresh: withFresh),
      history: const [],
      chatOf: (net) => chat = HeldChat(net)
        ..holding = holding
        ..history['c-new'] = [if (withFresh) hello]
        ..history['c1'] = [],
    );
    return chat;
  }

  Future<void> openFresh(WidgetTester t) async {
    app(t).read(openConversationProvider.notifier).open(fresh.id);
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => const MessageScreen(title: 'Cara Lee'),
        ),
      ),
    );
    await hop(t);
    await until(
      t,
      'the write box',
      () async => byKey('composer-field').evaluate().isNotEmpty,
    );
  }

  Future<HeldChat> freshDuringRead(
    WidgetTester t, {
    required bool live,
    int busyRounds = 0,
  }) async {
    final chat = await run(t);
    await listStored(t);
    chat.holding = true;
    final file = sql.sqlite3.open('${dir.path}/sis_store.sqlite');
    if (busyRounds > 0) {
      file.execute("PRAGMA key = \"x'$key'\";");
      file.select('SELECT count(*) FROM sqlite_master');
      file.execute('BEGIN EXCLUSIVE');
    }
    unawaited(
      app(t)
          .read(conversationListProvider.notifier)
          .refresh()
          .catchError((_) {}),
    );
    await wait(t, 1);
    expect(chat.gates, hasLength(1), reason: 'setup: the older read is out');
    chat.conversationsResult = Ok(rows(withFresh: true));
    if (live) {
      chat.deliver(hello);
    } else {
      unawaited(app(t).read(conversationListProvider.notifier).startWith('uc'));
    }
    for (var i = 0; i < busyRounds; i++) {
      await hop(t);
    }
    if (busyRounds > 0) file.execute('ROLLBACK');
    file.close();
    await wait(t, 1);
    return chat;
  }

  Future<void> leaveLandRestart(WidgetTester t, HeldChat chat) async {
    await t.binding.handlePopRoute();
    await wait(t, 2);
    await hop(t);
    expect(
      await stored(t, 'c-new'),
      'typed words',
      reason: 'setup: the text is on the phone',
    );
    // hop gives the store real time: a deletion must be done before the close.
    chat.answer(chat.gates.take(1));
    await wait(t, 3);
    for (var i = 0; i < 3; i++) {
      await hop(t);
    }
    chat.holding = false;
    chat.answer(chat.gates);
    await wait(t, 3);
    for (var i = 0; i < 3; i++) {
      await hop(t);
    }
    await close(t);
    await run(t, withFresh: true);
    await until(
      t,
      'the row of the new chat',
      () async => byKey('conversation-c-new').evaluate().isNotEmpty,
    );
    await t.tap(byKey('conversation-c-new'));
    await hop(t);
    await wait(t, 3);
    await hop(t);
  }

  String box(WidgetTester t) =>
      t.widget<TextField>(byKey('composer-field')).controller!.text;

  testWidgets('a chat started during a list read keeps the typed text', (
    WidgetTester t,
  ) async {
    final chat = await freshDuringRead(t, live: false);
    await openFresh(t);
    await t.enterText(byKey('composer-field'), 'typed words');
    await wait(t, 2);
    await hop(t);
    await leaveLandRestart(t, chat);
    expect(box(t), 'typed words', reason: 'after the restart');
    await close(t);
  });

  testWidgets(
    'a chat a live message brought during a list read keeps the typed text',
    (WidgetTester t) async {
      final chat = await freshDuringRead(t, live: true);
      await openFresh(t);
      await t.enterText(byKey('composer-field'), 'typed words');
      await wait(t, 2);
      await hop(t);
      await leaveLandRestart(t, chat);
      expect(box(t), 'typed words', reason: 'after the restart');
      await close(t);
    },
  );

  testWidgets(
    'the reply goes with the text: both are there after the restart',
    (WidgetTester t) async {
      final chat = await freshDuringRead(t, live: true);
      await openFresh(t);
      await until(
        t,
        'the message to answer',
        () async => byKey('message-n1').evaluate().isNotEmpty,
      );
      await t.longPress(byKey('message-n1'));
      await wait(t, 2);
      await hop(t);
      await t.tap(byKey('menu-reply'));
      await wait(t, 2);
      await hop(t);
      await t.enterText(byKey('composer-field'), 'typed words');
      await wait(t, 2);
      await hop(t);
      expect(byKey('reply-bar'), findsOneWidget, reason: 'setup');
      await leaveLandRestart(t, chat);
      expect(box(t), 'typed words', reason: 'after the restart');
      expect(byKey('reply-bar'), findsOneWidget, reason: 'after the restart');
      await close(t);
    },
  );

  testWidgets(
    'a text saved before the first answer of the run stays at that answer',
    (WidgetTester t) async {
      final chat = await run(t, holding: true);
      await until(t, 'the first read', () async => chat.gates.isNotEmpty);
      expect(chat.gates, isNotEmpty, reason: 'setup: the first read is out');
      await save(t, 'c8');
      expect(await stored(t, 'c8'), 'words', reason: 'setup');
      chat.holding = false;
      chat.answer(chat.gates);
      await listStored(t);
      await wait(t, 3);
      expect(await stored(t, 'c8'), 'words');
      await close(t);
    },
  );

  testWidgets('a chat that is really gone loses its text at the next answer', (
    WidgetTester t,
  ) async {
    final chat = await run(t, withFresh: true);
    await listStored(t);
    await save(t, 'c-new');
    expect(await stored(t, 'c-new'), 'words', reason: 'setup');
    chat.conversationsResult = Ok(rows());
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
  });

  for (final rounds in [1, 3, 8]) {
    testWidgets(
      'the store is busy for $rounds rounds when the older read is asked: the typed text stays',
      (WidgetTester t) async {
        final chat = await freshDuringRead(t, live: true, busyRounds: rounds);
        await openFresh(t);
        await t.enterText(byKey('composer-field'), 'typed words');
        await wait(t, 2);
        await hop(t);
        await leaveLandRestart(t, chat);
        expect(box(t), 'typed words', reason: 'after the restart');
        await close(t);
      },
    );
  }
}

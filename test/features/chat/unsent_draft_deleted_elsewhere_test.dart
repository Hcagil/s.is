// An unsent text in a chat that was deleted on the account's other device.
// Real encrypted store on disk.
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
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import 'unsent_draft_gone_test.dart'
    show HidingChat, bob, byKey, close, save, stored, wait;

const cara = Member(userId: 'uc', displayName: 'Cara Lee');
const other = Conversation(id: 'c2', other: cara);

void main() {
  late Directory dir;
  late String key;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ProviderContainer app(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(SisApp)));

  final kept = <String>{};

  Future<HidingChat> run(WidgetTester t) async {
    kept.clear();
    late HidingChat chat;
    await startApp(
      t,
      net: Net(),
      dir: dir,
      key: key,
      rows: [
        Conversation(
          id: 'c1',
          other: bob,
          lastMessage: 'old two',
          lastMessageAt: DateTime.now().toUtc(),
          lastSenderId: 'ub',
        ),
        other,
      ],
      history: const [],
      chatOf: (net) => chat = HidingChat(net, kept)
        ..history['c1'] = []
        ..startResult = const Ok('c1'),
    );
    await listStored(t);
    return chat;
  }

  void refresh(WidgetTester t) => unawaited(
    app(t).read(conversationListProvider.notifier).refresh().catchError((_) {}),
  );

  Future<void> deleteOnOtherDevice(WidgetTester t, HidingChat chat) async {
    chat.conversationsResult = const Ok([other]);
    kept.add('c1');
    refresh(t);
    await until(
      t,
      'the row of the deleted chat going',
      () async => byKey('conversation-c1').evaluate().isEmpty,
    );
  }

  testWidgets(
    'typed after the deletion, opened again from the contact: the text stays',
    (WidgetTester t) async {
      final chat = await run(t);
      await deleteOnOtherDevice(t, chat);
      // FILL 1
      unawaited(app(t).read(conversationListProvider.notifier).startWith('ub'));
      await wait(t, 1);
      app(t).read(openConversationProvider.notifier).open('c1');
      unawaited(
        Navigator.of(t.element(find.byType(Scaffold).first)).push(
          MaterialPageRoute<void>(
            builder: (_) => const MessageScreen(title: 'Bob Stone'),
          ),
        ),
      );
      await hop(t);
      await until(
        t,
        'the write box',
        () async => byKey('composer-field').evaluate().isNotEmpty,
      );
      await t.enterText(byKey('composer-field'), 'typed words');
      await wait(t, 2);
      await hop(t);
      expect(await stored(t, 'c1'), 'typed words', reason: 'setup: saved');
      await t.binding.handlePopRoute();
      await wait(t, 2);
      await hop(t);
      for (var i = 0; i < 2; i++) {
        refresh(t);
        await wait(t, 5);
        await hop(t);
        await hop(t);
        expect(
          await stored(t, 'c1'),
          'typed words',
          reason: 'list answer $i without the chat',
        );
      }
      await close(t);
    },
  );

  testWidgets('typed before the deletion on the other device goes', (
    WidgetTester t,
  ) async {
    final chat = await run(t);
    // FILL 2
    await save(t, 'c1');
    expect(await stored(t, 'c1'), 'words', reason: 'setup');
    await deleteOnOtherDevice(t, chat);
    await until(
      t,
      'the removal of the text',
      () async =>
          await app(t).read(draftStoreProvider).load('u1', 'c1') == null,
    );
    await close(t);
  });
}

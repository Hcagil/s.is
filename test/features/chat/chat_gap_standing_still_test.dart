// test/features/chat/chat_gap_standing_still_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

import 'package:sis/l10n/app_localizations.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

// Recent, so an own message may still be edited.
final _t0 = DateTime.now().toUtc().subtract(const Duration(minutes: 121));

/// [n] messages, one a minute; every tenth body says "needle".
List<Message> _history(int n) => [
  for (var i = 0; i < n; i++)
    Message(
      id: 'c1-$i',
      conversationId: 'c1',
      senderId: i.isEven ? 'u1' : 'u2',
      body: i % 10 == 0 ? 'needle $i' : 'hay $i',
      createdAt: _t0.add(Duration(minutes: i)),
    ),
];

void main() {
  late ChatFake chat;
  late ProviderContainer c;

  MessagesController messages() => c.read(messagesProvider.notifier);

  Future<void> frames(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester t, {
    int n = 120,
    String? query,
    String? hit,
  }) async {
    chat = ChatFake()..history['c1'] = _history(n);
    c = await settled(
      ProviderContainer.test(
        overrides: [
          ...videoOverrides(),
          chatRepositoryProvider.overrideWithValue(chat),
          presenceRepositoryProvider.overrideWithValue(PresenceFake()),
          sessionControllerProvider.overrideWith(_SignedIn.new),
        ],
      ),
    );
    addTearDown(c.dispose);
    c.read(openConversationProvider.notifier).open('c1');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MessageScreen(
            title: 'Bob',
            initialSearchQuery: query,
            initialSearchHitId: hit,
          ),
        ),
      ),
    );
    await frames(t);
  }

  Finder list() => find
      .descendant(
        of: find.byType(MessageScreen),
        matching: find.byType(Scrollable),
      )
      .first;

  ScrollPosition position(WidgetTester t) =>
      t.state<ScrollableState>(list()).position;

  /// Drags toward older messages until the newest is [far] away.
  Future<void> scrollUpBy(WidgetTester t, double far) async {
    for (var i = 0; i < 40 && position(t).extentBefore < far; i++) {
      await t.drag(list(), const Offset(0, 300));
      await t.pump();
    }
  }

  List<Message> shown() => c.read(messagesProvider).value!;

  Future<void> readUp(WidgetTester t) async {
    await open(t);
    chat.confirmSubscription();
    await scrollUpBy(t, 1500);
    await frames(t);
  }

  Message fresh(String id, String sender) => Message(
        id: id,
        conversationId: 'c1',
        senderId: sender,
        body: 'fresh one',
        createdAt: _t0.add(const Duration(days: 2)),
      );

  testWidgets('an edit of a shown row happens at once', (t) async {
    await readUp(t);
    final m = shown().firstWhere((m) => m.id == 'c1-114');
    chat.deliver(fresh('c1-new', 'u2'));
    await messages().editMessage(m, 'changed text');
    await frames(t);
    expect(
      shown().firstWhere((x) => x.id == 'c1-114').body,
      'changed text',
    );
    expect(
      shown().any((x) => x.id == 'c1-new'),
      isFalse,
      reason: 'stands still',
    );
  });

  testWidgets('a delete for everyone of a shown row happens at once',
      (t) async {
    await readUp(t);
    final m = shown().firstWhere((m) => m.id == 'c1-114');
    chat.deliver(fresh('c1-new', 'u2'));
    await messages().deleteForEveryone(m);
    await frames(t);
    expect(
      shown().where((x) => x.id == 'c1-114' && x.body == 'hay 114'),
      isEmpty,
    );
    expect(
      shown().any((x) => x.id == 'c1-new'),
      isFalse,
      reason: 'stands still',
    );
  });

  testWidgets('own message takes the person to the newest', (t) async {
    await readUp(t);
    await t.enterText(
        find.byKey(const ValueKey('composer-field')), 'mine now');
    await frames(t);
    await t.tap(find.byKey(const ValueKey('composer-send')));
    await frames(t, 30);
    expect(position(t).extentBefore, 0);
    expect(find.text('mine now', findRichText: true), findsOneWidget);
  });
}

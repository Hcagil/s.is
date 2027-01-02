// test/features/chat/chat_gap_screen_rig.dart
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
import 'package:sis/l10n/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/reaction_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

final t0 = DateTime.now().toUtc().subtract(const Duration(days: 1));

late ChatFake chat;
late ReactionFake reactions;
late ProviderContainer c;

Message row(int i) => Message(
  id: 'c1-$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: t0.add(Duration(minutes: i)),
);

List<Message> rows(int n) => [for (var i = 0; i < n; i++) row(i)];

MessagesController messages() => c.read(messagesProvider.notifier);

List<int> shown() => [
  for (final m in c.read(messagesProvider).value ?? const <Message>[])
    int.parse(m.id.substring(3)),
];

Future<void> pumpUntil(
  WidgetTester t,
  String what,
  bool Function() done,
) async {
  for (var i = 0; i < 600; i++) {
    if (done()) return;
    await t.pump(const Duration(milliseconds: 50));
  }
  fail('never happened: $what');
}

Future<void> still(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openChat(
  WidgetTester t, {
  int n = 120,
  Future<int?>? unread,
  ChatFake? fake,
}) async {
  chat = (fake ?? ChatFake())..history['c1'] = rows(n);
  reactions = ReactionFake();
  c = await settled(
    ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        reactionRepositoryProvider.overrideWithValue(reactions),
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
        home: MessageScreen(title: 'Bob', initialUnread: unread),
      ),
    ),
  );
  await pumpUntil(t, 'first page', () => shown().isNotEmpty);
  await still(t);
  chat.confirmSubscription();
  await still(t);
}

Finder list() => find
    .descendant(
      of: find.byType(MessageScreen),
      matching: find.byType(Scrollable),
    )
    .first;

ScrollPosition position(WidgetTester t) =>
    t.state<ScrollableState>(list()).position;

double up(WidgetTester t) => position(t).extentBefore;

Future<void> scrollUp(WidgetTester t, {double far = 1500}) async {
  for (var i = 0; i < 40 && position(t).extentBefore < far; i++) {
    await t.drag(list(), const Offset(0, 300));
    await t.pump();
  }
  await still(t);
  expect(up(t), greaterThan(far - 1), reason: 'fixture: scrolled up');
}

Future<void> scrollDownToEnd(WidgetTester t) async {
  for (var i = 0; i < 400 && (up(t) > 0 || messages().isJumped); i++) {
    await t.drag(list(), const Offset(0, -600));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
  }
  await still(t);
}

Map<int, double> place(WidgetTester t, {int upTo = 400}) {
  final out = <int, double>{};
  for (var i = 0; i < upTo; i++) {
    final f = find.text('hay $i', findRichText: true);
    if (f.evaluate().length == 1) {
      final y = t.getTopLeft(f).dy;
      if (y > 80 && y < 500) out[i] = y;
    }
  }
  return out;
}

void expectSamePlace(Map<int, double> before, Map<int, double> after) {
  expect(before, isNotEmpty, reason: 'fixture: messages on screen');
  for (final e in before.entries) {
    expect(after[e.key], isNotNull, reason: 'hay ${e.key} left the screen');
    expect(after[e.key], closeTo(e.value, 1.0), reason: 'hay ${e.key} moved');
  }
}

void expectNoGap(int last) {
  final s = shown();
  expect(s.last, last, reason: 'the newest came in');
  expect(s, [
    for (var i = s.first; i <= last; i++) i,
  ], reason: 'no gap, each once, in order');
}

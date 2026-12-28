// test/features/chat/chat_gap_reading_place_test.dart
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
import 'package:sis/core/failure.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

import 'package:sis/l10n/app_localizations.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

final _t0 = DateTime.utc(2026, 9, 1, 8);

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

  /// Visible message texts and their top position on screen.
  Map<String, double> place(WidgetTester t) {
    final out = <String, double>{};
    for (var i = 0; i < 120; i++) {
      final s = i % 10 == 0 ? 'needle $i' : 'hay $i';
      final f = find.text(s, findRichText: true);
      if (f.evaluate().length == 1) {
        final y = t.getTopLeft(f).dy;
        if (y > 80 && y < 500) out[s] = y;
      }
    }
    return out;
  }

  Future<void> scrollDownToEnd(WidgetTester t) async {
    for (
      var i = 0;
      i < 400 && (position(t).extentBefore > 0 || messages().isJumped);
      i++
    ) {
      await t.drag(list(), const Offset(0, -600));
      await frames(t, 2);
    }
    await frames(t, 10);
  }

  for (final missed in [1, 60, 130, 700]) {
    for (final how in ['rejoin', 'back', 'failed page']) {
      testWidgets(
        '$missed missed, $how: the list stands still until scrolled down',
        (t) async {
          final n = missed == 1 ? 121 : 120;
          await open(t, n: n);
          await scrollUpBy(t, 1500);
          await frames(t);
          final before = place(t);
          expect(before, isNotEmpty, reason: 'fixture: messages on screen');
          chat.history['c1'] = _history(n + missed);
          if (how == 'failed page') {
            chat.messagesAroundResult = const Err(
              NetworkFailure('No connection', retryable: true),
            );
          }
          if (how == 'back') {
            messages().catchUp();
          } else {
            messages().verifyNewest(force: true);
          }
          await frames(t, 40);
          final after = place(t);
          final ids = [for (final m in c.read(messagesProvider).value!) m.id];
          expect(ids.last, 'c1-${n - 1}', reason: 'the list stands still');
          expect(
            ids,
            containsAll([
              for (final k in before.keys) 'c1-${k.split(' ').last}',
            ]),
            reason: 'rows around the reading place left the list',
          );
          for (final e in before.entries) {
            expect(after[e.key], isNotNull, reason: '${e.key} left the screen');
            expect(
              after[e.key],
              closeTo(e.value, 1.0),
              reason: '${e.key} moved',
            );
          }
          chat.messagesAroundResult = null;
          await scrollDownToEnd(t);
          final end = [
            for (final m in c.read(messagesProvider).value!)
              int.parse(m.id.substring(3)),
          ];
          expect(end.last, n + missed - 1, reason: 'the missed ones came in');
          expect(end, [
            for (var i = end.first; i <= end.last; i++) i,
          ], reason: 'no gap, each once, in order');
        },
      );
    }
  }
}

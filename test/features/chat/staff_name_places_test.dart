// Every other place that shows the name of a staff chat: with the names known
// from the start, and with names that arrive while the place is open.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/shared_content.dart';

import '../../support/fakes.dart';
import '../../support/l10n.dart';
import '../../support/staff_name_app.dart';

/// One text shared from another app.
class _Intake implements ShareIntake {
  SharedContent? waiting = const SharedContent(text: 'shared hello');
  @override
  Future<SharedContent?> take() async {
    final c = waiting;
    waiting = null;
    return c;
  }

  @override
  Stream<void> get arrivals => const Stream<void>.empty();

  @override
  Future<PickedImage?> readPhoto(SharedItem item) async => null;

  @override
  Future<void> discard(SharedContent content) async {}
}

final standIn = l10nTr.staffChatTitleFallback;
bool draws(WidgetTester t, Finder f, String s) =>
    textsIn(t, f).any((x) => x.contains(s));

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(byKey(key));
  await frames(t);
}

typedef Open = Future<void> Function(WidgetTester t, ChatFake chat);

class Place {
  const Place(
    this.name,
    this.where,
    this.open, {
    this.pinned = false,
    this.archived = false,
    this.shared = false,
  });

  final String name;
  final String where;
  final Open open;
  final bool pinned;
  final bool archived;
  final bool shared;
}

Future<void> openForward(WidgetTester t) async {
  await tapKey(t, 'conversation-c1');
  await t.longPress(byKey('message-m-bob'));
  await frames(t);
  await tapKey(t, 'menu-forward');
  expect(byKey('forward-page'), findsOneWidget, reason: 'fixture');
}

final places = [
  Place('the forward page', 'forward-s1', (t, _) => openForward(t)),
  Place(
    'the share page',
    'forward-s1',
    (t, _) async => frames(t),
    shared: true,
  ),
  Place('the card of a new message', 'message-notice', (t, chat) async {
    await tapKey(t, 'conversation-c1');
    chat.deliver(hit('m-new', staffId, 'new words', 0));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
  }),
  Place(
    'the pinned row',
    'conversation-s1',
    (t, _) async => frames(t),
    pinned: true,
  ),
  Place('the archived row', 'archived-tile-s1', (t, _) async {
    await t.drag(byKey('conversation-list'), const Offset(0, 120));
    await frames(t);
    await tapKey(t, 'archived-chats-row');
  }, archived: true),
  Place(
    'the head of the chat',
    'conversation-title',
    (t, _) => tapKey(t, 'conversation-s1'),
  ),
  Place('the info page', 'group-name', (t, _) async {
    await tapKey(t, 'conversation-s1');
    await tapKey(t, 'conversation-title');
  }),
];

Future<void> start(WidgetTester t, Place p, StaffRegistryFake staff) async {
  final chat = await pumpStaffApp(
    t,
    staff: staff,
    chat: staffChatFake(staffPinned: p.pinned, staffArchived: p.archived),
    share: p.shared ? _Intake() : null,
  );
  await p.open(t, chat);
  expect(byKey(p.where), findsOneWidget, reason: 'fixture: ${p.name} is open');
}

void main() {
  for (final p in places) {
    testWidgets('${p.name} shows the stand-in although the name is known', (
      WidgetTester t,
    ) async {
      await start(t, p, StaffRegistryFake(stored: staffNames()));
      expect(draws(t, byKey(p.where), staffTr), isTrue, reason: 'no name');
      expect(
        draws(t, byKey(p.where), standIn),
        isFalse,
        reason: 'the stand-in is shown',
      );
      await t.pumpAndSettle(const Duration(seconds: 6));
    });

    testWidgets(
      '${p.name} keeps the stand-in when the name arrives while it is open',
      (WidgetTester t) async {
        final gate = Completer<void>();
        await start(
          t,
          p,
          StaffRegistryFake(refreshResult: Ok(staffNames()), refreshGate: gate),
        );
        expect(
          draws(t, byKey(p.where), standIn),
          isTrue,
          reason: 'fixture: no name yet',
        );
        gate.complete();
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(
          draws(t, byKey(p.where), staffTr),
          isTrue,
          reason: 'the stand-in stays',
        );
        await t.pumpAndSettle(const Duration(seconds: 6));
      },
    );
  }

  group('the search of the forward page', () {
    Future<void> typeForward(WidgetTester t, String s) async {
      await t.enterText(
        find.descendant(
          of: byKey('forward-search'),
          matching: find.byType(EditableText),
          matchRoot: true,
        ),
        s,
      );
      await frames(t);
    }

    for (final typed in [
      'Örnek',
      'örnek',
      'ÖRNEK',
      'İş',
      'iş od',
      'IŞ',
      'odası',
      'ODASI',
      'Ornek',
    ]) {
      testWidgets(
        'typing "$typed" finds the staff chat as it finds a group with the same words',
        (WidgetTester t) async {
          await pumpStaffApp(t, staff: StaffRegistryFake(stored: staffNames()));
          await openForward(t);
          await typeForward(t, typed);
          final group = byKey('forward-g1').evaluate().isNotEmpty;
          expect(
            byKey('forward-s1').evaluate().isNotEmpty,
            group,
            reason: 'group found: $group',
          );
        },
      );
    }

    testWidgets(
      'part of the name finds the staff chat too, another word only the group',
      (WidgetTester t) async {
        await pumpStaffApp(t, staff: StaffRegistryFake(stored: staffNames()));
        await openForward(t);
        await typeForward(t, 'Örnek');
        expect(byKey('forward-g1'), findsOneWidget);
        expect(byKey('forward-s1'), findsOneWidget);
        await typeForward(t, 'Bahçe');
        expect(byKey('forward-g1'), findsOneWidget);
        expect(byKey('forward-s1'), findsNothing);
      },
    );

    testWidgets(
      'typing the stand-in finds the staff chat although its name is known',
      (WidgetTester t) async {
        await pumpStaffApp(t, staff: StaffRegistryFake(stored: staffNames()));
        await openForward(t);
        await typeForward(t, standIn);
        expect(byKey('forward-s1'), findsNothing);
      },
    );
  });
}

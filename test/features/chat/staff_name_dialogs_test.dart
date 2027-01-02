import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/notifications/domain/notification_settings.dart';

import '../../support/fakes.dart';
import '../../support/l10n.dart';
import '../../support/staff_name_app.dart';

/// Helper to get all visible RichText strings.
List<String> shown(WidgetTester t) => [
  for (final w in t.widgetList<RichText>(find.byType(RichText)))
    w.text.toPlainText(),
];

/// Pump a few frames to allow async UI updates.
Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// Tap a widget by key and wait for frames.
Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(byKey(key));
  await frames(t);
}

/// Open the delete confirmation box for the staff chat.
Future<void> openDeleteBox(WidgetTester t) async {
  await t.longPress(byKey('conversation-s1'));
  await frames(t);
  await tapKey(t, 'chat-menu-select');
  await tapKey(t, 'selection-delete');
  expect(
    byKey('delete-chat-ok'),
    findsOneWidget,
    reason: 'fixture: the box is open',
  );
}

/// Open the muted list for the staff chat.
Future<void> openMuted(WidgetTester t) async {
  await tapKey(t, 'home-settings');
  await tapKey(t, 'settings-notifications');
  expect(byKey('unmute-conversation-s1'), findsOneWidget, reason: 'fixture');
}

/// Check if the delete box shows a name that is not the fallback.
bool boxNames(WidgetTester t, String n) =>
    shown(t).any((x) => x.contains(n) && x != n && !x.contains(groupTitle));

/// Check if the muted list shows a name that is not the fallback.
bool listNames(WidgetTester t, String n) => shown(t).any((x) => x.contains(n));

void main() {
  final standIn = l10nTr.staffChatTitleFallback;

  testWidgets('the delete box names the staff chat by its server name', (
    WidgetTester t,
  ) async {
    await pumpStaffApp(t, staff: StaffRegistryFake(stored: staffNames()));
    await openDeleteBox(t);
    expect(boxNames(t, staffTr), isTrue);
    expect(shown(t).any((x) => x.contains(standIn)), isFalse);
    await t.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets(
    'the delete box takes the name when it arrives while the box is open',
    (WidgetTester t) async {
      final gate = Completer<void>();
      await pumpStaffApp(
        t,
        staff: StaffRegistryFake(
          refreshResult: Ok(staffNames()),
          refreshGate: gate,
        ),
      );
      await openDeleteBox(t);
      expect(boxNames(t, standIn), isTrue, reason: 'fixture: no name yet');
      gate.complete();
      await frames(t);
      expect(boxNames(t, staffTr), isTrue);
      expect(boxNames(t, standIn), isFalse);
      await t.pumpAndSettle(const Duration(seconds: 6));
    },
  );

  testWidgets('the muted list names the staff chat by its server name', (
    WidgetTester t,
  ) async {
    await pumpStaffApp(
      t,
      staff: StaffRegistryFake(stored: staffNames()),
      mutes: const [Mute(kind: MuteKind.conversation, target: staffId)],
    );
    await openMuted(t);
    expect(listNames(t, staffTr), isTrue);
    expect(shown(t).any((x) => x.contains(standIn)), isFalse);
    await t.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets(
    'the muted list takes the name when it arrives while it is open',
    (WidgetTester t) async {
      final gate = Completer<void>();
      await pumpStaffApp(
        t,
        staff: StaffRegistryFake(
          refreshResult: Ok(staffNames()),
          refreshGate: gate,
        ),
        mutes: const [Mute(kind: MuteKind.conversation, target: staffId)],
      );
      await openMuted(t);
      expect(listNames(t, standIn), isTrue, reason: 'fixture: no name yet');
      gate.complete();
      await frames(t);
      expect(listNames(t, staffTr), isTrue);
      expect(listNames(t, standIn), isFalse);
      await t.pumpAndSettle(const Duration(seconds: 6));
    },
  );
}

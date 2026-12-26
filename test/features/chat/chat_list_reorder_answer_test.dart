import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../profile/avatar_widgets_test.dart'
    show byKey, home, picturesIn, green;
import 'chat_list_refresh_keeps_rows_test.dart' show people, snapshot, refresh;

void main() {
  testWidgets(
    'an answer in another order keeps rows, photos and the reading place',
    (WidgetTester t) async {
      final w = people();
      await home(t, w);

      // Scroll to make c3 the top visible row
      await t.drag(byKey('conversation-c3'), const Offset(0, -900));
      await t.pumpAndSettle();

      final before = snapshot(t);
      final tops = {for (final k in before.keys) k: t.getTopLeft(byKey(k)).dy};
      final height = tops.values.elementAt(1) - tops.values.first;

      // Prepare a server answer that moves c28 to the top
      final rows = (w.chat.conversationsResult as Ok<List<Conversation>>).value;
      final old = rows.firstWhere((c) => c.id == 'c28');
      final moved = Conversation(
        id: old.id,
        other: old.other,
        lastMessage: old.lastMessage,
        lastMessageAt: DateTime.now().toUtc(),
        lastSenderId: old.lastSenderId,
      );
      w.chat.conversationsResult = Ok<List<Conversation>>([
        moved,
        ...rows.where((c) => c.id != 'c28'),
      ]);

      // Make all avatar loads fail so a rebuilt row would lose its photo
      for (var i = 0; i < 30; i++) {
        w.chat.avatarFailures['profile/p$i/a.jpg'] = const NetworkFailure(
          'No connection',
          retryable: true,
        );
      }

      w.chat.holdList();
      addTearDown(w.chat.releaseList);

      final done = refresh(t, before.keys.first);

      // Pump 60 frames while the answer is pending
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      w.chat.releaseList();

      // Pump another 60 frames to let the UI settle
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }

      await done;
      await t.pumpAndSettle();

      // No exception or error widget
      expect(t.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);

      // Count of rows still present
      var stillPresent = 0;
      for (final k in before.keys) {
        if (byKey(k).evaluate().isNotEmpty) {
          stillPresent++;
          // Same element instance
          expect(identical(t.element(byKey(k)), before[k]), isTrue);
          // Photo still present and unchanged
          final pics = picturesIn(byKey(k));
          expect(pics, isNotEmpty);
          expect(pics.every((b) => listEquals(b, green)), isTrue);
          // Position moved at most one row height
          final dy = t.getTopLeft(byKey(k)).dy;
          expect((dy - tops[k]!).abs(), lessThanOrEqualTo(height + 0.5));
        }
      }
      expect(stillPresent, greaterThanOrEqualTo(before.length - 1));
      // The new order really arrived: c28 is now above c0.
      await t.drag(byKey(before.keys.first), const Offset(0, 9000));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(byKey('conversation-c28')).dy,
        lessThan(t.getTopLeft(byKey('conversation-c0')).dy),
      );
    },
  );
}

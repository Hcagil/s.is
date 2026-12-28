// Emptying the waiting line fails on a replaced phone (the store is busy):
// the phone still signs out, and he is still told how many unsent messages
// are gone: signing out deletes the whole store file.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message_store.dart';

import 'replaced_phone_test.dart' hide main;

/// The waiting line of a busy store: it cannot be emptied, and says so.
class BusyQueue extends QueueFake {
  BusyQueue(super.unsent);

  @override
  Future<void> clear() async {
    clears++;
    throw const StoreWriteException();
  }
}

class BusyWorld extends World {
  BusyWorld() : super(unsent: const {'u1': 3});
  final busy = BusyQueue(const {'u1': 3});

  @override
  QueueFake get queue => busy;
}

void main() {
  testWidgets(
    'the waiting line cannot be emptied: signed out all the same, and told how many are gone',
    (WidgetTester t) async {
      final w = BusyWorld();
      await t.pumpWidget(w.app());
      await turns(t);
      expect(row, findsOneWidget, reason: 'fixture: the stored list is shown');
      w.auth.last.deny();
      await frames(t, 200);
      expect(t.takeException(), isNull);
      expect(
        w.queue.clears,
        greaterThanOrEqualTo(1),
        reason: 'fixture: it was asked to empty',
      );
      expect(w.queue.saved['u1'], hasLength(3), reason: 'fixture: still there');
      expectReplacedScreen('emptying failed');
      expect(w.auth.signOuts, 1, reason: 'the phone is not signed out');
      expect(w.push.forgotten, ['device-token-1']);
      expect(
        find.byKey(const ValueKey('replaced-unsent')),
        findsOneWidget,
        reason: 'not told that unsent messages are gone',
      );
      expect(
        find.text('3 unsent messages were deleted from this phone.'),
        findsOneWidget,
      );
    },
  );
}

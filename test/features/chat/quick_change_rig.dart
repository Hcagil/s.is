// A server that has "read" at once but whose answer comes late, per chat.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/fakes.dart';
import 'profile_pages_test.dart' show World, back, byKey, openId, settle;

/// A chat fake that delays the completion of a read operation until a gate is
/// released. The gate is a [Completer] stored in [gates] keyed by the
/// conversation id. The [markRead] method waits for the gate before returning.
class GateChat extends ChatFake {
  GateChat() : super(latency: const Duration(milliseconds: 2), self: 'u1');

  final gates = <String, Completer<void>>{};

  @override
  Future<Result<void>> markRead(String conversationId) async {
    final gate = gates[conversationId];
    final r = await super.markRead(conversationId);
    if (gate != null) await gate.future;
    return r;
  }
}

/// A world that uses [GateChat] as its chat implementation. The world is
/// configured with the same self id as the chat fake.
class SlowWorld extends World {
  SlowWorld() : super(self: 'u1');

  final slow = GateChat();

  @override
  ChatFake get chat => slow;
}

/// Returns the number of times the conversation with [id] has been marked as
/// read in the given world.
int told(SlowWorld w, String id) =>
    w.chat.markedRead.where((c) => c == id).length;

/// Returns the unread count for the conversation with [id] in the given world.
int unread(SlowWorld w, String id) =>
    (w.chat.conversationsResult as Ok<List<Conversation>>).value
        .singleWhere((c) => c.id == id)
        .unread;

/// Initiates a read operation for the conversation with [id] and waits until
/// the read is acknowledged. The read will be delayed until the gate is
/// released.
Future<void> leaveSlow(WidgetTester t, SlowWorld w, String id) async {
  w.slow.gates[id] = Completer<void>();
  final n = told(w, id);
  await back(t);
  expect(told(w, id), greaterThan(n), reason: 'fixture: "read" is on its way');
}

/// Releases the gate for the conversation with [id], allowing the delayed
/// read to complete.
Future<void> answer(WidgetTester t, SlowWorld w, String id) async {
  w.slow.gates.remove(id)!.complete();
  await settle(t);
  await settle(t);
}

/// Verifies that the conversation with [id] is open, the expected text is
/// displayed, and a message can be sent.
Future<void> usable(
  WidgetTester t,
  SlowWorld w,
  String id,
  String shown,
) async {
  expect(
    find.byType(MessageScreen),
    findsOneWidget,
    reason: 'fixture: he looks at a chat',
  );
  expect(openId(t), id, reason: 'the late answer closed the new opening');
  expect(
    find.text(shown, findRichText: true).hitTestable(),
    findsOneWidget,
    reason: 'the chat shows its messages',
  );
  await t.enterText(byKey('composer-field').hitTestable(), 'typed now');
  await settle(t);
  await t.tap(byKey('composer-send').hitTestable());
  await settle(t);
  expect(
    w.chat.sent.map((s) => (s.conversationId, s.body)),
    contains((id, 'typed now')),
    reason: 'nothing can be sent',
  );
}

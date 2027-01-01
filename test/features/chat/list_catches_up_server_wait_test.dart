import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import 'list_catches_up_after_network_test.dart' show Server, wait, startApp;
import 'list_while_store_busy_screen_test.dart' show BusyList;
import 'list_while_store_busy_test.dart' show conv, alice, carol, offline;

class Busy extends Server {
  Result<List<Conversation>>? refuse;
  final List<int> asked = <int>[];
  int tick = 0;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    if (refuse != null) {
      calls.add('conversations');
      asked.add(tick);
      return refuse!;
    }
    return super.conversations();
  }
}

Future<void> run(WidgetTester t, Busy chat, int tenths) async {
  for (var i = 0; i < tenths; i++) {
    chat.tick++;
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<(Busy, StreamController<void>)> started(WidgetTester t) async {
  final chat = Busy();
  chat.conversationsResult = Ok([
    conv('c1', alice, 'alice old'),
    conv('c2', carol, 'carol old'),
  ]);
  final rejoined = StreamController<void>.broadcast();
  await startApp(
    t,
    chat,
    rejoined.stream,
    BusyList()
      ..busy = false
      ..saved.clear(),
  );
  await wait(t, 3);
  return (chat, rejoined);
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await wait(t, 1);
}

void main() {
  testWidgets(
    'without that answer the pauses are 5, 10 and 15 s plus 0 to 3 s',
    (WidgetTester t) async {
      final (chat, rejoined) = await started(t);
      chat.refuse = const Err(offline);
      rejoined.add(null);
      await run(t, chat, 600);
      final gaps = <int>[];
      for (var i = 1; i < chat.asked.length; i++) {
        if (chat.asked[i] - chat.asked[i - 1] > 20) {
          gaps.add(chat.asked[i] - chat.asked[i - 1]);
        }
      }
      expect(gaps[0], inInclusiveRange(49, 82));
      expect(gaps[1], inInclusiveRange(99, 132));
      expect(gaps[2], inInclusiveRange(149, 182));
      await close(t);
    },
  );
}

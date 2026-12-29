import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/offline_app.dart' show hop;
import 'read_above_rig.dart';

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  const away = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await hop(t);
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  for (final held in [false, true]) {
    testWidgets(
      held
          ? 'left while the read is unanswered: after background and back a new message stays unread'
          : 'left: after background and back a new message stays unread',
      (WidgetTester t) async {
        server.readRows = server.rows.length - 1;
        await runApp(t);

        if (held) chat.holdMarkRead();
        await openByTap(t);
        await leave(t);
        await lifecycle(t, away);
        await arrives(t, 'while away');
        final told = server.told;
        await lifecycle(t, back);
        await frames(t);
        if (held) {
          chat.releaseMarkRead();
          await frames(t);
        }
        expect(server.told, told, reason: 'the app said read');
        expect(server.unread, 1);
        expect(number(t), 1);
      },
    );
  }

  testWidgets('control: an open chat is marked read when the app comes back', (
    WidgetTester t,
  ) async {
    server.readRows = server.rows.length - 1;
    await runApp(t);

    await openByTap(t);
    await lifecycle(t, away);

    server.rows.add(
      Message(
        id: 'c1-away',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'while away',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    final told = server.told;
    expect(server.unread, greaterThan(0));

    await lifecycle(t, back);
    await frames(t);
    expect(server.told, greaterThan(told));
    expect(server.unread, 0);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/notifications/application/notification_settings_controller.dart';
import 'package:sis/features/notifications/domain/notification_settings.dart';

import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';
import 'chat_list_failed_refresh_test.dart' show frames, heldRefresh;

void main() {
  testWidgets(
    'a chat muted while the muted chats and the list are re-read stays muted when the older answers land',
    (WidgetTester t) async {
      final chat = ChatFake()
        ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
      await pumpCardList(t, chat: chat);
      final c = ProviderScope.containerOf(
        t.element(byKey('conversation-c1')),
        listen: false,
      );
      final server = c.read(
        notificationSettingsRepositoryProvider,
      ) as NotificationSettingsFake;
      final asked = server.calls.where((x) => x == 'mutes').length;
      server.mutesResult = const Ok(<Mute>[]);
      server.holdMutes();
      addTearDown(server.releaseMutes);
      c.invalidate(mutesProvider);
      final h = await heldRefresh(t, chat, chat.conversationsResult);
      expect(
        server.calls.where((x) => x == 'mutes').length,
        greaterThan(asked),
        reason: 'the muted chats are being re-read',
      );
      await openCard(t, 'c2');
      await t.tap(byKey('chat-menu-mute'));
      await frames(t);
      await t.tap(byKey('chat-mute-oneHour'));
      await frames(t);
      server.releaseMutes();
      chat.releaseList();
      await frames(t);
      await h.done;
      await frames(t);
      expect(server.muteCalls, hasLength(1), reason: 'the server was asked');
      expect(
        byKey('muted-c2'),
        findsOneWidget,
        reason: 'after the older answers',
      );
    },
  );
}

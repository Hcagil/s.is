import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/sticker.dart';

import '../../support/held_send_chat.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/location_fakes.dart';
import '../../support/sticker_fakes.dart';
import '../../support/video_fakes.dart';

class _Session extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

void main() {
  late MemorySendQueueStore store;
  setUp(() => store = MemorySendQueueStore());

  Future<void> hop(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 5; j++) {
        await t.pump(const Duration(milliseconds: 5));
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
  }

  /// One run of the app, with its own server fakes.
  Future<
    ({
      ProviderContainer c,
      StickerRepoFake stickers,
      HeldSendChat chat,
      FakeLocationShare location,
    })
  >
  run(WidgetTester t) async {
    final stickers = StickerRepoFake();
    final chat = HeldSendChat();
    final location = FakeLocationShare();
    final c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: store),
        chatRepositoryProvider.overrideWithValue(chat),
        stickerRepositoryProvider.overrideWithValue(stickers),
        recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
        sessionControllerProvider.overrideWith(_Session.new),
        locationShareRepositoryProvider.overrideWithValue(location),
      ],
    );
    // Simulate a retryable failure for conversation list
    chat.conversationsResult = const Err(
      NetworkFailure('No connection', retryable: true),
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await hop(t);
    return (c: c, stickers: stickers, chat: chat, location: location);
  }

  final s1 = starterStickerId(1);

  testWidgets('a sticker does not wait for the chat list', (t) async {
    final a = await run(t);
    a.c.read(sendQueueProvider.notifier).enqueueSticker('c1', s1);
    await hop(t);
    expect(a.stickers.sends, hasLength(1));
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a location does not wait for the chat list', (t) async {
    final a = await run(t);
    a.c
        .read(sendQueueProvider.notifier)
        .enqueueLocation(
          'c1',
          SharedLocation(lat: 1, lng: 2, name: 'Pier', address: ''),
        );
    await hop(t);
    expect(a.location.calls, hasLength(1));
    await t.pump(const Duration(seconds: 30));
  });
}

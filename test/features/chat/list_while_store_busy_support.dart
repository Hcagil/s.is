// One app run over a busy store, for the chat list rules.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/pending_push_messages_provider.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/drift_stores.dart';
import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';
import 'list_while_store_busy_test.dart' hide main;

/// The real saved list, counting who it was asked for.
class CountingList extends DriftChatListSnapshotStore {
  CountingList(super.store);
  final asked = <String>[];
  int busy = 0;

  @override
  Future<({({List<Conversation> list, List<Message> push})? saved})?>
  loadUnlessBusy(String ownerId) async {
    asked.add(ownerId);
    final r = await super.loadUnlessBusy(ownerId);
    if (r == null) busy++;
    return r;
  }
}

class Session extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);

  void become(SessionState s) => state = AsyncData(s);
}

/// One app run. The test owns the store: ending the run does not close it, so
/// only the list itself can end its asking.
class Sis {
  Sis(StoreHarness h, String key, this.chat) {
    final store = driftStore('me', h.dir, key);
    addTearDown(store.close);
    list = CountingList(store);
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        sessionControllerProvider.overrideWith(() => session),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pendingPushMessagesProvider.overrideWithValue(Pending(const [])),
        messageStoreProvider.overrideWith((ref) => store),
        chatListSnapshotStoreProvider.overrideWith((ref) => list),
      ],
    );
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(
      conversationListProvider,
      (_, next) => seen.add(next),
      fireImmediately: true,
    );
  }

  final ChatFake chat;
  final session = Session();
  final seen = <AsyncValue<List<Conversation>>>[];
  late final CountingList list;
  late final ProviderContainer c;

  String? preview(String id) =>
      seen.last.value?.where((x) => x.id == id).firstOrNull?.lastMessage;
}

/// Holds the file until the returned call, at the latest until the test ends.
void Function() hold(StoreHarness h, String key) {
  final f = lock(h, key);
  var held = true;
  void release() {
    if (!held) return;
    held = false;
    unlock(f);
  }

  addTearDown(release);
  return release;
}

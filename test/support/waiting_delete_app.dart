import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/data/supabase_chat_delete_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_group_settings_repository.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/presence/data/supabase_presence_repository.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/data/supabase_profile_repository.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/core/failure.dart';

import 'door_host.dart';
import 'drift_stores.dart';
import 'fakes.dart';
import 'file_fakes.dart';
import 'key_directory_fakes.dart';
import 'video_fakes.dart';

Future<void> until(
  bool Function() done,
  String what, {
  int seconds = 25,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

class _SignedIn extends SessionController {
  _SignedIn(this.member);
  final Member member;
  @override
  Future<SessionState> build() async => Allowed(member);
}

/// Publishes a new phone identity for [live]; returns its engine over [store].
Future<DriftSessionEngine> lockedPhone(
  SupabaseClient live,
  DriftMessageStore store,
) async {
  final me = live.auth.currentUser!.id;
  final olm = OlmKeyEngine();
  final account = await olm.create();
  account.generateOneTimeKeys(5);
  account.generateFallbackKey();
  final published = await SupabaseKeyDirectory(live).publish(
    identityKey: account.identityKey,
    signingKey: account.signingKey,
    deviceSignature: account.sign(
      deviceStatement(me, account.identityKey, account.signingKey),
    ),
    oneTimeKeys: account.unpublishedOneTimeKeys,
    fallbackKey: account.unpublishedFallbackKey,
  );
  expect(published, isA<Ok<int>>(), reason: 'publish failed: $published');
  account.markPublished();
  expect(
    await DriftOlmPickleStore(store).save(account.pickle(FakePickleKeys.key)),
    isTrue,
  );
  return DriftSessionEngine(
    store: store,
    keys: olm,
    sessions: olm,
    pickleKey: FakePickleKeys(),
  );
}

/// One member's app over the real server (behind a door) and the real on-phone store.
class WaitingDeleteApp {
  WaitingDeleteApp._(this.me, this.dir, this.door, this.client);
  final String me;
  final Directory dir;
  final DoorHost door;
  final SupabaseClient client;
  late final ProviderContainer c;

  static Future<WaitingDeleteApp> start(
    SupabaseClient live, {
    bool locked = false,
    WaitingDeleteApp? restartOf,
  }) async {
    final door = DoorHost();
    final app = WaitingDeleteApp._(
      live.auth.currentUser!.id,
      restartOf?.dir ?? await Directory.systemTemp.createTemp('wm-'),
      door,
      await doorSignedIn(live, door),
    );
    final store = driftStore(app.me, app.dir, 'ab' * 32);
    final queue = DriftSendQueueStore(store);
    final olm = OlmKeyEngine();
    // A new start keeps the phone identity: nothing is published again.
    final engine = !locked
        ? null
        : restartOf == null
        ? await lockedPhone(live, store)
        : DriftSessionEngine(
            store: store,
            keys: olm,
            sessions: olm,
            pickleKey: FakePickleKeys(),
          );
    app.c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: queue),
        messageStoreProvider.overrideWithValue(store),
        cipherChatMemoryProvider.overrideWithValue(
          DriftSecurityCodeStore(
            store: store,
            sessions: OlmKeyEngine(),
            pickleKey: FakePickleKeys(),
          ),
        ),
        sessionControllerProvider.overrideWith(
          () => _SignedIn(Member(userId: app.me, displayName: app.me)),
        ),
        chatRepositoryProvider.overrideWithValue(
          SupabaseChatRepository(app.client),
        ),
        groupSettingsRepositoryProvider.overrideWithValue(
          SupabaseGroupSettingsRepository(app.client),
        ),
        chatDeleteRepositoryProvider.overrideWithValue(
          SupabaseChatDeleteRepository(app.client),
        ),
        presenceRepositoryProvider.overrideWithValue(
          SupabasePresenceRepository(app.client),
        ),
        profileRepositoryProvider.overrideWithValue(
          SupabaseProfileRepository(app.client),
        ),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        // The first one is the message store, overridden above.
        ...driftStoreOverrides(app.dir, 'ab' * 32).skip(1),
        draftStoreProvider.overrideWithValue(DriftDraftStore(store)),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: '${app.dir.path}/kept'),
        ),
        if (engine != null) ...[
          queuedCiphertextsProvider.overrideWithValue(queue),
          keyEngineProvider.overrideWithValue(OlmKeyEngine()),
          keyDirectoryProvider.overrideWithValue(
            SupabaseKeyDirectory(app.client),
          ),
          sessionEngineProvider.overrideWithValue(engine),
          encryptedMessageRepositoryProvider.overrideWithValue(
            SupabaseEncryptedMessageRepository(app.client),
          ),
        ],
      ],
    );
    addTearDown(() async {
      await quit(app.c);
      await app.client.dispose();
      if (await app.dir.exists()) await app.dir.delete(recursive: true);
    });
    app.c.listen(sessionControllerProvider, (_, _) {});
    app.c.listen(currentUserIdProvider, (_, _) {});
    app.c.listen(conversationListProvider, (_, _) {});
    app.c.listen(chatDeleteProvider, (_, _) {});
    app.c.listen(sendQueueProvider, (_, _) {});
    app.c.listen(messagesProvider, (_, _) {});
    await app.c.read(sessionControllerProvider.future);
    await app.c.read(conversationListProvider.future);
    return app;
  }

  /// The app dies: nothing more leaves, the folder stays for a new start.
  Future<void> kill() async {
    door.online = false;
    await quit(c);
  }

  List<Conversation> get rows =>
      c.read(conversationListProvider).value ?? const [];
  bool lists(String id) => rows.any((c) => c.id == id);
  Conversation row(String id) => rows.firstWhere((c) => c.id == id);
  ChatDeleteState get state => c.read(chatDeleteProvider);
  ChatDelete get delete => c.read(chatDeleteProvider.notifier);

  List<String> shown() => [
    for (final m in c.read(messagesProvider).value ?? const <Message>[]) m.body,
  ];

  List<Message> waiting(String conv) =>
      c.read(sendQueueProvider)[conv] ?? const <Message>[];

  String draft(String conv) =>
      c.read(draftsProvider.notifier).draftFor(conv).text;

  void open(String conv) =>
      c.read(openConversationProvider.notifier).open(conv);

  void close() => c.read(openConversationProvider.notifier).close();

  /// Opens the chat, runs [add] and leaves the chat after the first failed try.
  Future<void> write(
    String conv,
    void Function(SendQueueController queue) add,
  ) async {
    open(conv);
    await until(() => shown().isNotEmpty, 'the old messages on screen');
    add(c.read(sendQueueProvider.notifier));
    await until(
      () => waiting(conv).length == 1 && door.refused > 0,
      'a first try without internet',
    );
    expect(waiting(conv), hasLength(1));
    close();
  }

  /// Where the message is now; printed by a failing test.
  Future<String> trace(String conv) async {
    final disk = await DriftSendQueueStore(
      c.read(messageStoreProvider) as DriftMessageStore,
    ).load(me);
    return 'writes:\n${door.log.join('\n')}\nwaiting: ${[for (final m in waiting(conv)) m.body]}\n'
        'waiting on disk: ${[for (final r in disk)
          if (r.conversationId == conv) r.body]}\n'
        'message box: "${draft(conv)}"\nchat in the list: ${lists(conv)}';
  }
}

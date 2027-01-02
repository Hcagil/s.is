// Phones of the locked chat seam tests.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/data/supabase_auth_repository.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/locked_sender.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/features/chat/data/supabase_locked_file_repository.dart';
import 'package:sis/features/chat/data/supabase_sticker_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/reaction_opener.dart';
import 'package:sis/features/chat/data/store/drift_reaction_store.dart';
import 'package:sis/features/chat/data/supabase_reaction_repository.dart';
import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/supabase_group_key_server.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'drift_stores.dart';
import 'fakes.dart';
import 'key_directory_fakes.dart';
import 'file_fakes.dart';
import 'sticker_fakes.dart';
import 'video_fakes.dart';

/// One phone of the locked chat seam tests, over the real server: queue, locker,
/// Olm, Megolm, file locking, stores, database and storage are the app's own;
/// the camera, notifications and presence are stand-ins.
const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';
const mark = 'ZQXMARK';

/// Everything a phone sent, byte for byte.
class Wire extends http.BaseClient {
  final _inner = http.Client();
  final sent = BytesBuilder();
  final urls = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    urls.add('${request.url}');
    sent.add(utf8.encode('\n${request.method} ${request.url}\n'));
    final body = await request.finalize().toBytes();
    sent.add(body);
    final copy = http.StreamedRequest(request.method, request.url)
      ..headers.addAll(request.headers)
      ..contentLength = body.length;
    copy.sink.add(body);
    copy.sink.close().ignore();
    return _inner.send(copy);
  }

  bool holds(List<int> what) => findBytes(sent.toBytes(), what);
}

/// Whether [what] stands somewhere in [all].
bool findBytes(List<int> all, List<int> what) {
  outer:
  for (var i = 0; i + what.length <= all.length; i++) {
    for (var j = 0; j < what.length; j++) {
      if (all[i + j] != what[j]) continue outer;
    }
    return true;
  }
  return false;
}

class App {
  App._(this.client, this.wire, this.dir, this.c, this.closeStore);

  final SupabaseClient client;
  final Wire wire;
  final Directory dir;
  final ProviderContainer c;
  final Future<void> Function() closeStore;

  String get id => client.auth.currentUser!.id;
  SendQueueController get queue => c.read(sendQueueProvider.notifier);

  static Future<App> start(String email, {int level = myLockLevel}) async {
    final wire = Wire();
    final client = SupabaseClient(
      _url,
      _key,
      httpClient: wire,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    try {
      await client.auth.signInWithPassword(email: email, password: _pw);
    } on AuthException {
      await client.auth.signUp(email: email, password: _pw);
    }
    expect(await client.rpc('activate_session'), isTrue);
    final id = client.auth.currentUser!.id;
    final dir = await Directory.systemTemp.createTemp('lk-');
    final store = driftStore(id, dir, 'cd' * 32);
    final olm = OlmKeyEngine();
    final account = await olm.create()
      ..generateOneTimeKeys(5)
      ..generateFallbackKey();
    final keys = SupabaseKeyDirectory(client);
    final published = await keys.publish(
      identityKey: account.identityKey,
      signingKey: account.signingKey,
      deviceSignature: account.sign(
        deviceStatement(id, account.identityKey, account.signingKey),
      ),
      oneTimeKeys: account.unpublishedOneTimeKeys,
      fallbackKey: account.unpublishedFallbackKey,
    );
    expect(published, isA<Ok<int>>());
    expect(await keys.setLockLevel(level), isA<Ok<void>>());
    account.markPublished();
    await DriftOlmPickleStore(store).save(account.pickle(FakePickleKeys.key));
    final engine = DriftSessionEngine(
      store: store,
      keys: olm,
      sessions: olm,
      pickleKey: FakePickleKeys(),
    );
    final queue = DriftSendQueueStore(store);
    final cache = FileAttachmentCache(root: () async => dir);
    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: queue),
        queuedCiphertextsProvider.overrideWithValue(queue),
        messageStoreProvider.overrideWithValue(store),
        attachmentCacheProvider.overrideWithValue(cache),
        chatRepositoryProvider.overrideWith(
          (ref) => SupabaseChatRepository(
            client,
            cache: cache,
            opener: ref.read(messageOpenerProvider),
          ),
        ),
        chatFileRepositoryProvider.overrideWithValue(
          SupabaseChatFileRepository(client, httpClient: () => wire),
        ),
        // Main makes the preview smaller; here it only marks that it was asked.
        lockedPreviewProvider.overrideWithValue(
          (preview) async => Uint8List.fromList([...preview, 0x21]),
        ),
        lockedFileRepositoryProvider.overrideWithValue(
          SupabaseLockedFileRepository(client, cache, httpClient: () => wire),
        ),
        stickerRepositoryProvider.overrideWithValue(
          SupabaseStickerRepository(client),
        ),
        recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: dir.path),
        ),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        // The chat list asks it before it believes an empty answer.
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(
            client,
            GoogleSignIn.instance,
            googleWebClientId: '',
          ),
        ),
        sessionControllerProvider.overrideWith(
          () => DrivenSession(Allowed(Member(userId: id, displayName: 'lk'))),
        ),
        keyEngineProvider.overrideWithValue(olm),
        keyDirectoryProvider.overrideWithValue(keys),
        sessionEngineProvider.overrideWithValue(engine),
        groupEngineProvider.overrideWithValue(
          DriftGroupEngine(
            store: store,
            accounts: olm,
            pickleKey: FakePickleKeys(),
          ),
        ),
        groupKeyServerProvider.overrideWithValue(
          SupabaseGroupKeyServer(client),
        ),
        reactionStoreProvider.overrideWithValue(DriftReactionStore(store)),
        reactionRepositoryProvider.overrideWith(
          (ref) => SupabaseReactionRepository(
            client,
            opener: ref.read(reactionOpenerProvider),
          ),
        ),
        encryptedMessageRepositoryProvider.overrideWithValue(
          SupabaseEncryptedMessageRepository(client),
        ),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    return App._(client, wire, dir, c, store.close);
  }

  Future<void> close() async {
    c.dispose();
    await closeStore();
    await client.dispose();
    await dir.delete(recursive: true);
  }

  Future<void> drained(String chat) async {
    final end = DateTime.now().add(const Duration(seconds: 25));
    while ((c.read(sendQueueProvider)[chat] ?? const []).isNotEmpty) {
      if (DateTime.now().isAfter(end)) fail('the queue did not drain');
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    expect(c.read(draftsProvider.notifier).consumeFailure(chat), isNull);
  }

  Future<Message> read(String chat, String message) async =>
      switch (await c.read(chatRepositoryProvider).messages(chat)) {
        Ok(:final value) => value.firstWhere((m) => m.id == message),
        Err(:final failure) => fail('read: $failure'),
      };
}

T okOf<T>(Result<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final failure) => fail('$failure'),
};

/// A real 1x1 PNG with the mark behind it, so the picture code can read it.
final photo = Uint8List.fromList([
  ...base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
  ...utf8.encode('$mark-photo-bytes'),
]);

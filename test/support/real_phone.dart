// A phone of the proof runs: the app's own GroupLocker, TextLocker, opener,
// Olm and Megolm engines (the compiled vodozemac library) and encrypted store,
// wired as main.dart wires them. Only the server is played by the test: the
// key directory and the group key server answer whatever the test says.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/catch_up_mark.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/data/store/drift_ballot_store.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/group_key_server.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/key_engine.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import 'drift_stores.dart';
import 'fakes.dart';
import 'key_directory_fakes.dart';

/// The key directory as the server plays it: [keys] is what it says of each
/// user, [claims] the one-time keys it hands out (each once).
class PlayedDirectory implements KeyDirectory {
  final keys = <String, ClaimedKeys>{};
  final claims = <String, List<ClaimedKeys>>{};

  @override
  Future<Result<ClaimedKeys?>> identity(String userId) async =>
      Ok(keys[userId]);

  @override
  Future<Result<ClaimedKeys?>> claim(String userId) async {
    final list = claims[userId];
    if (list == null || list.isEmpty) return Ok(keys[userId]);
    return Ok(list.removeAt(0));
  }

  @override
  Future<Result<int>> publish({
    required String identityKey,
    required String signingKey,
    required String deviceSignature,
    required List<String> oneTimeKeys,
    String? fallbackKey,
  }) async => Ok(oneTimeKeys.length);

  @override
  Future<Result<void>> setLockLevel(int level) async => const Ok(null);

  @override
  Future<Result<PublishedStatus?>> status() async => const Ok(null);
}

/// The group key server as the test plays it; every call is recorded.
class PlayedKeyServer implements GroupKeyServer {
  GroupRoster members = const GroupRoster(
    lockable: true,
    locked: true,
    members: [],
  );
  final waitingKeys = <WaitingGroupKey>[];
  final asked = <GroupKeyRequest>[];
  final starts =
      <({String session, String signature, List<GroupKeyShare> shares})>[];
  final shares = <({String session, List<GroupKeyShare> shares})>[];
  final wanted = <String>[];

  @override
  Future<Result<GroupRoster>> roster(String conversationId) async =>
      Ok(members);

  @override
  Future<Result<void>> start({
    required String conversationId,
    required String sessionId,
    required String signature,
    required List<GroupKeyShare> shares,
  }) async {
    starts.add((session: sessionId, signature: signature, shares: shares));
    return const Ok(null);
  }

  @override
  Future<Result<void>> share(
    String sessionId,
    List<GroupKeyShare> shares,
  ) async {
    this.shares.add((session: sessionId, shares: shares));
    return const Ok(null);
  }

  @override
  Future<Result<List<WaitingGroupKey>>> waiting() async =>
      Ok(List.of(waitingKeys));

  @override
  Future<Result<void>> done(List<WaitingGroupKey> keys) async {
    waitingKeys.removeWhere(keys.contains);
    return const Ok(null);
  }

  @override
  Future<Result<void>> want(List<String> sessionIds) async {
    wanted.addAll(sessionIds);
    return const Ok(null);
  }

  @override
  Future<Result<List<GroupKeyRequest>>> requests() async => Ok(List.of(asked));
}

/// The catch-up as a server with nothing new: every run is one complete pass.
class _QuietSync extends StoreSyncController {
  _QuietSync(super.ref, this._mark);
  final CatchUpMark _mark;
  @override
  Future<void> run() async => _mark.passDone(_mark.stamp());
}

class RealPhone {
  RealPhone._(
    this.id,
    this.account,
    this.store,
    this.c,
    this.dir,
    this.server,
    this.folder,
    this.chat,
  );

  /// The server's list of chats as this phone reads it.
  final ChatFake chat;

  /// Where the store file is.
  final Directory folder;

  final String id;
  final KeyAccount account;
  final DriftMessageStore store;
  final ProviderContainer c;
  final PlayedDirectory dir;
  final PlayedKeyServer server;

  /// What the server says of this phone: its keys with one of its one-time keys.
  ClaimedKeys keys({String? otk, int level = lockLevelGroups}) => ClaimedKeys(
    identityKey: account.identityKey,
    signingKey: account.signingKey,
    deviceSignature: account.sign(
      deviceStatement(id, account.identityKey, account.signingKey),
    ),
    oneTimeKey: otk ?? '',
    isFallback: false,
    lockLevel: level,
  );

  /// Unused one-time keys of this phone, each as the server would hand it out.
  final List<String> freeKeys = [];

  static Future<RealPhone> make(
    String id, {
    required List<Conversation> chats,
    PlayedDirectory? dir,
    PlayedKeyServer? server,
    bool cleanUp = true,
  }) async {
    final folder = await Directory.systemTemp.createTemp('pf-');
    if (cleanUp) addTearDown(() => folder.delete(recursive: true));
    final store = driftStore(id, folder, 'ab' * 32);
    final olm = OlmKeyEngine();
    final account = await olm.create()
      ..generateOneTimeKeys(8)
      ..generateFallbackKey();
    final free = account.unpublishedOneTimeKeys;
    account.markPublished();
    await DriftOlmPickleStore(store).save(account.pickle(FakePickleKeys.key));
    final pickles = FakePickleKeys();
    final codes = DriftSecurityCodeStore(
      store: store,
      sessions: olm,
      pickleKey: pickles,
    );
    final chat = ChatFake(self: id)..conversationsResult = Ok(chats);
    final directory = dir ?? PlayedDirectory();
    final keyServer = server ?? PlayedKeyServer();
    final mark = CatchUpMark();
    final c = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => DrivenSession(Allowed(Member(userId: id, displayName: id))),
        ),
        messageStoreProvider.overrideWithValue(store),
        ballotStoreProvider.overrideWithValue(DriftBallotStore(store)),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        keyEngineProvider.overrideWithValue(olm),
        keyDirectoryProvider.overrideWithValue(directory),
        sessionEngineProvider.overrideWithValue(
          DriftSessionEngine(
            store: store,
            keys: olm,
            sessions: olm,
            pickleKey: pickles,
          ),
        ),
        groupEngineProvider.overrideWithValue(
          DriftGroupEngine(store: store, accounts: olm, pickleKey: pickles),
        ),
        groupKeyServerProvider.overrideWithValue(keyServer),
        securityCodeStoreProvider.overrideWithValue(codes),
        sendGuardProvider.overrideWithValue(codes),
        cipherChatMemoryProvider.overrideWithValue(codes),
        catchUpMarkProvider.overrideWithValue(mark),
        storeSyncProvider.overrideWith((ref) => _QuietSync(ref, mark)),
      ],
    );
    if (cleanUp) {
      addTearDown(() async {
        await store.close();
        c.dispose();
      });
    }
    await c.read(sessionControllerProvider.future);
    c.listen(currentUserIdProvider, (_, _) {});
    final phone = RealPhone._(
      id,
      account,
      store,
      c,
      directory,
      keyServer,
      folder,
      chat,
    );
    phone.freeKeys.addAll(free);
    return phone;
  }
}

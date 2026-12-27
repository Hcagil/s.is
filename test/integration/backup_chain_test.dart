@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/backup/application/backup_uploader.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/data/supabase_backup_repository.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/domain/backup_server.dart';
import 'package:sis/features/chat/data/store/drift_backup_source.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/drift_stores.dart';
import '../support/reach.dart';

/// The backup chain through the real stack: ana's locked messages go from
/// her real store through BackupUploader to the local Supabase, and open
/// again with the key kept on the device.
///
/// Needs the Rust library built and a freshly reset stack.
const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

Future<SupabaseClient> _signedIn(String email) async {
  final client = SupabaseClient(
    _url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    await client.auth.signInWithPassword(email: email, password: _pw);
  } on AuthException {
    await client.auth.signUp(email: email, password: _pw);
  }
  expect(client.auth.currentUser, isNotNull, reason: 'sign-in failed');
  expect(await client.rpc('activate_session'), isTrue);
  return client;
}

String _id(SupabaseClient c) => c.auth.currentUser!.id;

/// A locked message is accepted only after sender and peer published keys.
Future<void> _publishKeys(SupabaseClient client) async {
  final olm = OlmKeyEngine();
  final account = await olm.create();
  account.generateOneTimeKeys(5);
  account.generateFallbackKey();
  final published = await SupabaseKeyDirectory(client).publish(
    identityKey: account.identityKey,
    signingKey: account.signingKey,
    deviceSignature: account.sign(
      deviceStatement(_id(client), account.identityKey, account.signingKey),
    ),
    oneTimeKeys: account.unpublishedOneTimeKeys,
    fallbackKey: account.unpublishedFallbackKey,
  );
  expect(published, isA<Ok<int>>(), reason: 'publish failed: $published');
  account.markPublished();
}

String _uuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

class CountingRemote implements BackupRemote {
  CountingRemote(this.inner);

  final BackupRemote inner;
  int puts = 0;
  int starts = 0;

  @override
  Future<List<BackupVersion>> state() => inner.state();

  @override
  Future<int> start(Uint8List keyId, int? seen) {
    starts++;
    return inner.start(keyId, seen);
  }

  @override
  Future<List<BackupAnswer>> put(int version, List<BackupPutRow> rows) {
    puts++;
    return inner.put(version, rows);
  }

  @override
  Future<List<BackupStoredRow>> get(int version, List<String> messageIds) =>
      inner.get(version, messageIds);

  @override
  Future<List<BackupLockedRow>> locked(List<String> messageIds) =>
      inner.locked(messageIds);
}

void main() {
  late SupabaseClient ana, ben;
  late Directory dir;
  late String ab;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ana = await _signedIn('es-ana@mail.test');
    ben = await _signedIn('es-ben@mail.test');
    await _publishKeys(ana);
    await _publishKeys(ben);
    dir = await Directory.systemTemp.createTemp('bk-');
    // Tag searches are rate limited (RLMT1): search only when the chat
    // cannot be started yet (a rerun on the same stack has found them).
    Future<String> start(SupabaseClient from, SupabaseClient to) async {
      final repo = SupabaseChatRepository(from);
      var r = await repo.startDirectConversation(_id(to));
      if (r is Err) {
        await findTag(from, await tagOf(to), id: _id(to));
        r = await repo.startDirectConversation(_id(to));
      }
      return switch (r) {
        Ok(:final value) => value,
        Err(:final failure) => fail('start chat: $failure'),
      };
    }

    ab = await start(ana, ben);
  });

  tearDownAll(() async {
    await dir.delete(recursive: true);
    for (final c in [ana, ben]) {
      await c.dispose();
    }
  });

  test(
    'ana\'s locked messages are backed up once and open with her key',
    () async {
      final anaId = _id(ana);
      final store = driftStore(anaId, dir, 'cd' * 32);
      final messages = SupabaseEncryptedMessageRepository(ana);
      final bodies = <String, String>{
        _uuid(): 'metin bir',
        _uuid(): 'metin iki',
      };

      for (final entry in bodies.entries) {
        final sent = await messages.send(
          id: entry.key,
          conversationId: ab,
          ciphertext: 'AAAAAAAAAA',
          olmType: 0,
        );
        final sentHash = switch (sent) {
          Ok(:final value) => value.sentHash,
          Err(:final failure) => fail('send: $failure'),
        };
        expect(sentHash, isNotNull);
        await store.upsertAll([
          Message(
            id: entry.key,
            conversationId: ab,
            senderId: anaId,
            body: entry.value,
            createdAt: DateTime.now().toUtc(),
            sentHash: sentHash,
          ),
        ]);
      }

      final remote = SupabaseBackupRepository(ana);
      final source = DriftBackupSource(store);
      final cipher = RustBackupCipher();
      final keys = SecureBackupKeyStore(RustBackupCipher());
      final uploader = BackupUploader(
        remote: remote,
        source: source,
        keys: keys,
        cipher: cipher,
        person: () => anaId,
      );
      addTearDown(uploader.dispose);
      await uploader.run();

      final state = await remote.state();
      expect(state, hasLength(1));
      expect(state.single.current, isTrue);
      final version = state.single.version;
      final key = await keys.read(anaId, state.single.keyId);
      expect(key, isNotNull);

      final rows = await remote.get(version, bodies.keys.toList());
      expect(rows, hasLength(2));
      expect(rows.map((r) => r.message).toSet(), bodies.keys.toSet());
      for (final row in rows) {
        final opened = await cipher.open(
          key!,
          BackupRowBinding(
            owner: anaId,
            version: version,
            chat: ab,
            message: row.message,
            sender: anaId,
            kind: BackupRowKind.message,
            actor: backupNoActor,
            hash: row.hash,
          ),
          row.data,
        );
        expect(utf8.decode(opened), contains(bodies[row.message]!));
      }

      expect(
        await source.pending(
          BackupRowKind.message,
          me: anaId,
          version: version,
        ),
        isEmpty,
      );

      final counting = CountingRemote(remote);
      final again = BackupUploader(
        remote: counting,
        source: source,
        keys: keys,
        cipher: cipher,
        person: () => anaId,
      );
      addTearDown(again.dispose);
      await again.run();

      expect(counting.puts, 0);
      expect(counting.starts, 0);
      expect(await remote.state(), hasLength(1));
    },
  );
}

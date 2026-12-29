// guardLostPickleKey against a REAL SQLite3 Multiple Ciphers store file,
// written by the app's own store (DriftMessageStore + DriftOlmPickleStore) and
// keyed like production; the keychain is test/support/group_keychain.dart on
// the plugin's real channel. Contract: with an olm_account row and the pickle
// key gone from both groups, the store is renamed aside (never deleted) and
// the store key kept in both groups; otherwise, and on any error, nothing
// changes and nothing is thrown.
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/pickle_key.dart';
import 'package:sis/features/crypto/data/pickle_key_guard.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../../support/drift_stores.dart';
import '../../../support/group_keychain.dart';

final _orphan = RegExp(r'^sis_store\.orphan-\d+\.sqlite(-wal|-shm)?$');

void main() {
  late GroupKeychain kc;
  late Directory dir;
  late File file;

  setUp(() async {
    kc = GroupKeychain()..install();
    dir = await Directory.systemTemp.createTemp('sis-guard-');
    addTearDown(() async {
      await Process.run('chmod', ['-R', 'u+w', dir.path]);
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    file = storeFileIn(dir);
  });

  /// A real store file keyed with [key]; with [pickle], the account pickle
  /// row the app writes for its Olm account.
  Future<void> makeStore({required String key, String? pickle}) async {
    final store = driftStore('bob', dir, key);
    final pickles = DriftOlmPickleStore(store);
    if (pickle != null) {
      expect(await pickles.save(pickle), isTrue);
    } else {
      expect(await pickles.load(), isNull); // opens and creates the file
    }
    await store.close();
    expect(file.existsSync(), isTrue);
  }

  Future<void> guard({String? group = cryptoGroup}) => guardLostPickleKey(
    group: group,
    file: file,
    storeKey: StoreKey.inGroup(group),
    pickleKey: PickleKey.inGroup(group),
  );

  /// Lock the database exclusively.
  sql.Database lock() {
    final raw = sql.sqlite3.open(file.path);
    raw.execute('PRAGMA key = "x\'$validKeyA\'";');
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
  }

  /// Unlock the database.
  void unlock(sql.Database raw) {
    raw.execute('ROLLBACK');
    raw.close();
  }

  test('store busy at first, free soon after: the guard waits and then sets the store aside', () async {
    await makeStore(key: validKeyA, pickle: 'ACCOUNT-PICKLE');
    // Key gone: no pickleKeyName put
    kc.put(cryptoGroup, storeKeyName, validKeyA);
    final raw = lock();
    var done = false;
    final running = guard().then((_) => done = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    final doneWhileBusy = done;
    final stillThere = file.existsSync();
    unlock(raw);
    await running.timeout(const Duration(seconds: 60));
    expect(stillThere, isTrue);
    expect(
      doneWhileBusy,
      isFalse,
      reason: 'it gave up while the store was busy',
    );
    expect(file.existsSync(), isFalse);
    final names = [for (final f in dir.listSync()) p.basename(f.path)];
    expect(names, isNotEmpty);
    expect(names, everyElement(matches(_orphan)));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'store busy at first, no account pickle: nothing is set aside',
    () async {
      await makeStore(key: validKeyA);
      kc.put(cryptoGroup, storeKeyName, validKeyA);
      final raw = lock();
      final running = guard();
      await Future<void>.delayed(const Duration(seconds: 2));
      unlock(raw);
      await running.timeout(const Duration(seconds: 60));
      expect(file.existsSync(), isTrue);
      final names = [for (final f in dir.listSync()) p.basename(f.path)];
      expect(names, everyElement(isNot(matches(_orphan))));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('the pickle key appears while the guard waits for the busy store: nothing is set aside', () async {
    await makeStore(key: validKeyA, pickle: 'ACCOUNT-PICKLE');
    kc.put(cryptoGroup, storeKeyName, validKeyA);
    // no pickle key yet
    final raw = lock();
    var done = false;
    final running = guard().then((_) => done = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(done, isFalse, reason: 'setup: the guard is still waiting');
    kc.put(cryptoGroup, pickleKeyName, validKeyA);
    unlock(raw);
    await running.timeout(const Duration(seconds: 60));
    expect(file.existsSync(), isTrue);
    final names = [for (final f in dir.listSync()) p.basename(f.path)];
    expect(names, everyElement(isNot(matches(_orphan))));
  }, timeout: const Timeout(Duration(minutes: 2)));
  test(
    'store busy the whole time: returns without error and changes nothing',
    () async {
      await makeStore(key: validKeyA, pickle: 'ACCOUNT-PICKLE');
      kc.put(cryptoGroup, storeKeyName, validKeyA);
      final before = sha256.convert(file.readAsBytesSync()).toString();
      final raw = lock();
      await guard().timeout(const Duration(seconds: 90));
      unlock(raw);
      expect(file.existsSync(), isTrue);
      expect(sha256.convert(file.readAsBytesSync()).toString(), before);
      expect(kc.get(cryptoGroup, storeKeyName), validKeyA);
      expect(kc.get(cryptoGroup, pickleKeyName), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

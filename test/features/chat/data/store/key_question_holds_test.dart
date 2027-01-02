// DriftMessageStore.holdsKeys(), "are there stored keys?": true or false only
// when the read really ran, otherwise it throws. A wrong "no" makes the app
// write a new key over an old account. Throwaway keys, real store files.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/pickle_key.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../../../support/drift_stores.dart';
import '../../../../support/group_keychain.dart';

const _bound = Duration(seconds: 60);

/// What a call ended with: its value, or its error.
Future<Object?> outcome(Future<Object?> Function() call) async {
  try {
    return await call().timeout(_bound);
  } catch (e) {
    return e;
  }
}

void main() {
  late GroupKeychain kc;
  late Directory dir;
  final open = <DriftMessageStore>[];

  setUp(() async {
    kc = GroupKeychain()..install();
    dir = await Directory.systemTemp.createTemp('sis-holds-keys-');
  });

  tearDown(() async {
    for (final s in open) {
      await s.close();
    }
    open.clear();
    await dir.delete(recursive: true);
  });

  DriftMessageStore store() {
    final s = driftStore('bob', dir, validKeyA);
    open.add(s);
    return s;
  }

  /// The app needs its key, and it is gone from the keychain.
  Future<Object?> askForKey(DriftMessageStore s) => outcome(
    PickleKey.inGroup(cryptoGroup, hasPickles: s.holdsKeys).loadOrCreate,
  );

  void threw(Object? answer) {
    expect(answer, isNot(isA<bool>()), reason: 'it answered without reading');
    expect(answer, isNot(isA<TimeoutException>()), reason: 'it never ended');
  }

  void noNewKey(Object? answer) {
    expect(kc.writes(), isEmpty, reason: 'a new key over the old account');
    expect(answer, isNot(isA<List<int>>()), reason: 'a key was handed out');
  }

  Future<DriftMessageStore> withAccount() async {
    final s = store();
    expect(await DriftOlmPickleStore(s).save('ACCOUNT-PICKLE'), isTrue);
    return s;
  }

  sql.Database hold() {
    final raw = sql.sqlite3.open(storeFileIn(dir).path);
    raw.execute("PRAGMA key = \"x'$validKeyA'\";");
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
  }

  void free(sql.Database raw) {
    raw.execute('ROLLBACK');
    raw.close();
  }

  // 1
  test('busy: throws, no new key; free again: true', () async {
    final s = await withAccount();
    final raw = hold();
    final a = await outcome(s.holdsKeys);
    final k = await askForKey(s);
    free(raw);
    threw(a);
    noNewKey(k);
    expect(await s.holdsKeys(), isTrue);
  });

  // 2
  test('busy while it opens: throws, no new key; free again: true', () async {
    final first = await withAccount();
    await first.close();
    final raw = hold();
    final s = store();
    final a = await outcome(s.holdsKeys);
    final k = await askForKey(s);
    free(raw);
    threw(a);
    noNewKey(k);
    expect(await s.holdsKeys(), isTrue);
  });

  // 3
  test('closed: throws, no new key', () async {
    final s = await withAccount();
    await s.close();
    threw(await outcome(s.holdsKeys));
    noNewKey(await askForKey(s));
  });

  // 4
  test('a disk error: throws, no new key', () async {
    await Directory(storeFileIn(dir).path).create();
    final s = store();
    threw(await outcome(s.holdsKeys));
    noNewKey(await askForKey(s));
  });

  // 5
  test('an erased store: throws, no new key', () async {
    final s = await withAccount();
    await s.clear();
    threw(await outcome(s.holdsKeys));
    noNewKey(await askForKey(s));
  });

  test('a store without an owner: throws, no new key', () async {
    final s = driftStore('', dir, validKeyA);
    open.add(s);
    threw(await outcome(s.holdsKeys));
    noNewKey(await askForKey(s));
  });

  test('keys there: true, no new key', () async {
    final s = await withAccount();
    expect(await s.holdsKeys(), isTrue);
    noNewKey(await askForKey(s));
  });

  // 6
  test('really empty: false, a new key is made', () async {
    final s = store();
    expect(await s.holdsKeys(), isFalse);
    expect(await askForKey(s), isA<List<int>>());
    expect(kc.writes(), hasLength(1));
  });
}

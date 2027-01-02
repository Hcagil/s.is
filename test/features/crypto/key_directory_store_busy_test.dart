import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:sis/core/failure.dart';

import '../../support/key_directory_fakes.dart';
import '../chat/data/store/store_harness.dart';

/// The real pickle store; tells when a read has ended.
class GatedPickles implements OlmPickleStore {
  GatedPickles(this.real);
  final DriftOlmPickleStore real;
  final loadDone = Completer<void>();
  void Function()? onLoadDone;

  @override
  Future<String?> load() async {
    try {
      return await real.load();
    } finally {
      if (!loadDone.isCompleted) {
        onLoadDone?.call();
        loadDone.complete();
      }
    }
  }

  @override
  Future<bool> save(String pickle) => real.save(pickle);

  @override
  Future<bool> update(Future<String?> Function(String? current) change) =>
      real.update(change);
}

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore store;
  late GatedPickles gate;
  late FakeKeyDirectory dir;
  late ProviderContainer c;
  late String identity;
  late String signing;

  sql.Database lock() {
    final raw = sql.sqlite3.open(h.file.path);
    raw.execute('PRAGMA key = "x\'$key\'";');
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
  }

  void unlock(sql.Database raw) {
    raw.execute('ROLLBACK');
    raw.close();
  }

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    final account = await OlmKeyEngine().create();
    account.generateOneTimeKeys(20);
    account.generateFallbackKey();
    account.markPublished();
    identity = account.identityKey;
    signing = account.signingKey;
    final first = h.open(owner: 'u1', key: key);
    expect(
      await DriftOlmPickleStore(first).save(account.pickle(FakePickleKeys.key)),
      isTrue,
    );
    await first.close();
    store = h.open(owner: 'u1', key: key);
    addTearDown(store.close);
    gate = GatedPickles(DriftOlmPickleStore(store));
    dir = FakeKeyDirectory(<String>[]);
  });

  KeyDirectoryState state() => c.read(keyDirectoryControllerProvider);

  void start({required bool sameSession}) {
    dir.statusAnswers.add(
      Ok(
        PublishedStatus(
          identityKey: identity,
          signingKey: signing,
          oneTimeKeys: 50,
          hasFallback: true,
          fallbackUsed: false,
          sameSession: sameSession,
        ),
      ),
    );
    c = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => DrivenSession(
            const Allowed(Member(userId: 'u1', displayName: 'Maya')),
          ),
        ),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(OlmKeyEngine()),
        olmPickleStoreProvider.overrideWithValue(gate),
        pickleKeyStoreProvider.overrideWithValue(FakePickleKeys()),
      ],
    );
    addTearDown(c.dispose);
    c.listen(keyDirectoryControllerProvider, (_, _) {});
  }

  Future<void> until(bool Function() done) async {
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out, state is ${state()}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> expectSameAccount() async {
    for (final p in dir.publishes) {
      expect(p.identityKey, identity);
    }
    final saved = await DriftOlmPickleStore(store).load();
    final account = await OlmKeyEngine().restore(saved!, FakePickleKeys.key);
    expect(account.identityKey, identity);
  }

  test(
    'busy while the account is read: not lost, nothing published, then the same account',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final raw = lock();
      start(sameSession: true);
      await gate.loadDone.future.timeout(const Duration(seconds: 40));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final during = state();
      final publishedWhileBusy = dir.publishes.length;
      unlock(raw);
      expect(during, isNot(isA<KeysIdentityLost>()));
      expect(publishedWhileBusy, 0);
      await until(() => state() is KeysReady);
      await expectSameAccount();
    },
  );

  test(
    'free right after the read gave up, another session row: still the same account',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final raw = lock();
      gate.onLoadDone = () => unlock(raw);
      start(sameSession: false);
      await until(() => state() is KeysReady);
      await expectSameAccount();
    },
  );

  test(
    'store closed when the account is read: never "identity lost"',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      await store.close();
      start(sameSession: true);
      await gate.loadDone.future.timeout(const Duration(seconds: 40));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(state(), isNot(isA<KeysIdentityLost>()));
      expect(dir.publishes, isEmpty);
    },
  );
  test(
    'store free: ready with the same account',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      start(sameSession: true);
      await until(() => state() is KeysReady);
      await expectSameAccount();
    },
  );
}

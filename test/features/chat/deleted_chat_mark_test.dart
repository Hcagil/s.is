@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../support/deleted_chat_rig.dart';

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

void main() {
  test('deleting a chat keeps its private mark', () async {
    final p = await startPhone();
    await p.openC1();
    DriftSecurityCodeStore codes() => DriftSecurityCodeStore(
      store: p.store,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    );
    await codes().markHeld('c1', DateTime.utc(2026, 1, 1));
    expect(await codes().heldSince('c1'), isNotNull, reason: 'setup');
    p.open('g1');
    await quiet();
    await p.deleteC1();
    expect(await p.stored('c1'), isEmpty);
    expect(
      await codes().heldSince('c1'),
      isNotNull,
      reason: 'the private mark was erased',
    );
  });
}

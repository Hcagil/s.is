import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/secure_admin_file_store.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/core/failure.dart';

import '../../../support/secure_channel_fake.dart';

AdminFileEntry entry() => AdminFileEntry(
  id: 'f1',
  dir: AdminFileDir.down,
  name: 'a.txt',
  size: 100,
  state: AdminFileState.ready,
  at: 1797508800,
);

void main() {
  late SecureChannelFake kc;

  setUp(() {
    kc = SecureChannelFake();
    kc.install();
  });

  group('SecureAdminFileStore error handling', () {
    test('S1 save reports a refused write', () async {
      kc.failWrite = (_, _) => true;
      final store = SecureAdminFileStore();
      Object? err;
      try {
        await store.save([entry()]);
      } catch (e) {
        err = e;
      }
      expect(
        kc.calls.any((c) => c.method == 'write'),
        isTrue,
        reason: 'the failing write was reached',
      );
      expect(
        err,
        isA<Failure>(),
        reason: 'a failed save must reach the caller',
      );
    });

    test('S2 save control: roundtrip', () async {
      final store = SecureAdminFileStore();
      await store.save([entry()]);
      final newStore = SecureAdminFileStore();
      final loaded = await newStore.load();
      expect(loaded.length, 1);
      expect(loaded.first.id, 'f1');
    });

    test('C1 clear reports a refused delete', () async {
      final store = SecureAdminFileStore();
      await store.save([entry()]);
      kc.failDelete = (_, _) => true;
      Object? err;
      try {
        await store.clear();
      } catch (e) {
        err = e;
      }
      expect(
        kc.calls.any((c) => c.method == 'delete' || c.method == 'deleteAll'),
        isTrue,
        reason: 'the delete was reached',
      );
      expect(
        err,
        isA<Failure>(),
        reason: 'a failed clear must reach the caller',
      );
    });

    test('C2 clear control', () async {
      final store = SecureAdminFileStore();
      await store.save([entry()]);
      await store.clear();
      final newStore = SecureAdminFileStore();
      final loaded = await newStore.load();
      expect(loaded, isEmpty);
    });

    test(
      'C3 clear failure leaves the entry, so a caller cannot think it is wiped',
      () async {
        final store = SecureAdminFileStore();
        await store.save([entry()]);
        kc.failDelete = (_, _) => true;
        try {
          await store.clear();
        } catch (_) {}
        // reset failure to allow normal operation
        kc.failDelete = (_, _) => false;
        final newStore = SecureAdminFileStore();
        final loaded = await newStore.load();
        expect(
          loaded.length,
          1,
          reason: 'data still present after failed clear',
        );
      },
    );
  });
}

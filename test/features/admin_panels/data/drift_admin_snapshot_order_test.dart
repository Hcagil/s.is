// The real store: a clear that comes while a save is still running wins, so a wipe leaves no rows behind.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/drift_admin_snapshot_store.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';

import '../../chat/data/store/store_harness.dart';

void main() {
  for (var turns = 0; turns < 5; turns++) {
    test(
      'a clear $turns turns after a save started: nothing is left',
      () async {
        final h = await StoreHarness.create();
        final store = DriftAdminSnapshotStore(
          h.open(owner: 'owner-1', key: await h.newKey()),
        );
        final saving = store.save(
          AdminSavedSnapshot(
            epoch: 1,
            lastId: 1,
            snapshot: AdminSnapshot.empty,
          ),
        );
        for (var i = 0; i < turns; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        await store.clear();
        await saving;
        expect(await store.load(), isNull);
      },
    );
  }
}

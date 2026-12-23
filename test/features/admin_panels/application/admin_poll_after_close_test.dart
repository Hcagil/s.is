import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import 'admin_fakes.dart';

class HeldRepo extends FakeAdminRepository {
  Completer<void>? gate;
  int waiting = 0;
  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    final r = await super.fetch(afterId);
    final g = gate;
    if (g != null) {
      waiting++;
      await g.future;
    }
    return r;
  }
}

void later(int hops, void Function() body) =>
    scheduleMicrotask(() => hops == 0 ? body() : later(hops - 1, body));

void main() {
  test(
    'the panels close at any moment while a scheduled fetch ends: no error',
    () {
      final failed = <String>[];
      for (var hops = 0; hops <= 200; hops++) {
        runZonedGuarded(() {
          fakeAsync((a) {
            late HeldRepo repo;
            late FakeAdminUnlock unlock;
            late FakeAdminSnapshotStore store;
            late FakeAdminSeenStore seenStore;
            late ProviderContainer c;
            late AdminPanelsController ctrl;
            late DateTime now;

            repo = HeldRepo();
            unlock = FakeAdminUnlock();
            store = FakeAdminSnapshotStore();
            seenStore = FakeAdminSeenStore()
              ..saved = {
                'talk': <String>{},
                'questions': <String>{},
                'tasks': <String>{},
              };
            now = DateTime.utc(2026, 1, 1, 12);
            c = ProviderContainer(
              overrides: [
                adminPanelsRepositoryProvider.overrideWithValue(repo),
                adminUnlockProvider.overrideWithValue(unlock),
                adminSnapshotStoreProvider.overrideWithValue(store),
                adminSeenStoreProvider.overrideWithValue(seenStore),
                adminClockProvider.overrideWithValue(() => now),
              ],
            );
            c.listen(adminPanelsProvider, (_, _) {});
            ctrl = c.read(adminPanelsProvider.notifier);

            repo.fetchQueue = [
              [snapRow(1, 1, cursor: 5)],
            ];
            unawaited(ctrl.open('reason'));
            a.flushMicrotasks();
            ctrl.setForeground(true);
            a.flushMicrotasks();

            a.elapse(const Duration(seconds: 1));
            repo.gate = Completer<void>();
            for (var i = 0; i < 12 && repo.waiting == 0; i++) {
              now = now.add(const Duration(seconds: 1));
              a.elapse(const Duration(seconds: 1));
            }
            expect(
              repo.waiting,
              1,
              reason: 'setup: a scheduled fetch is running',
            );
            repo.gate!.complete();
            repo.gate = null;
            later(hops, c.dispose);
            a.flushMicrotasks();
            final calls = repo.fetchCalls.length;
            a.elapse(const Duration(seconds: 20));
            expect(
              repo.fetchCalls.length,
              calls,
              reason: 'closed: nothing is fetched any more',
            );
          });
        }, (e, _) => failed.add('$hops: ${e.toString().split("\n").first}'));
      }
      expect(failed, isEmpty);
    },
  );
}

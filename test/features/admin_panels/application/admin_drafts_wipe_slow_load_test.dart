// test/features/admin_panels/application/admin_drafts_wipe_slow_load_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/spy_admin_draft_store.dart';
import './admin_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

/// Session controller used in tests.
/// Keeps a static initial value that can be set before each test.
class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  /// Emit a new session state.
  void emit(SessionState s) => state = AsyncData(s);
}

/// A phone store whose reads wait for the test; each answers what was there when it was asked.
class SlowLoadStore extends SpyAdminDraftStore {
  SlowLoadStore(super.initial);
  final gate = Completer<void>();
  @override
  Future<Map<String, String>> load() async {
    loads++;
    final then = Map.of(saved);
    await gate.future;
    return then;
  }
}

const choice = '{"f":"x"}';
const before = {'talk:c1': 'old words', 'talk:c2': 'other', 'qc:Q-1': choice};

typedef Edit = Future<void> Function(AdminDrafts d);
final edits = <String, Edit>{
  'a caption is kept': (d) => d.keep('talk:c1', 'Better words'),
  'a draft is removed': (d) => d.remove('talk:c1'),
  'a question is marked as sent': (d) => d.markSent('Q-1', (
    at: 1,
    epoch: 1,
    message: const <String, Object?>{'kind': 'answer'},
    upSeq: 1,
  )),
};

final checks = <String, Future<void> Function(SlowLoadStore s, AdminDrafts d)>{
  'a caption is kept': (s, d) async {
    expect(s.saved['talk:c1'], 'Better words');
  },
  'a draft is removed': (s, d) async {
    expect(s.saved.containsKey('talk:c1'), isFalse);
  },
  'a question is marked as sent': (s, d) async {
    expect(s.saved['qc:Q-1'], isNotNull);
    expect(s.saved['qc:Q-1'], isNot(choice));
  },
};

/// Helper that builds a ProviderContainer with the required overrides
/// and returns the container together with the fake objects used.
Future<ProviderContainer> scope(
  SessionState initial, {
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  required SpyAdminDraftStore draftStore,
}) async {
  _Session.initial = initial;
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(seen),
      adminDraftStoreProvider.overrideWithValue(draftStore),
    ],
  );
  // Listen to the wipe provider to trigger it.
  c.listen(adminOwnerWipeProvider, (_, _) {});
  // Wait for the session controller to finish building.
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

void main() {
  group('adminOwnerWipeProvider (drafts) – slow first load', () {
    late ProviderContainer c;
    late FakeAdminRepository repo;
    late FakeAdminSnapshotStore snap;
    late FakeAdminSeenStore seen;

    setUp(() async {
      repo = FakeAdminRepository();
      snap = FakeAdminSnapshotStore();
      seen = FakeAdminSeenStore();
    });

    edits.forEach((name, edit) {
      test(
        '$name while the first load is slow, then the owner wipe: the store stays empty',
        () async {
          final store = SlowLoadStore(before);
          c = await scope(
            const Allowed(me),
            repo: repo,
            snap: snap,
            seen: seen,
            draftStore: store,
          );
          final done = edit(c.read(adminDraftsProvider));
          await pumpEventQueue();
          expect(
            store.loads,
            greaterThan(0),
            reason: 'setup: the load is on its way',
          );
          expect(store.saves, 0, reason: 'setup: nothing written yet');
          // Emit SignedOut to trigger wipe
          (c.read(sessionControllerProvider.notifier) as _Session).emit(
            const SignedOut(),
          );
          await pumpEventQueue();
          expect(store.clears, greaterThan(0), reason: 'setup: wiped');
          // Finish the slow load
          store.gate.complete();
          await done;
          await pumpEventQueue();
          await Future<void>.delayed(const Duration(milliseconds: 700));
          expect(store.saved, isEmpty);
          expect(store.saveLog.where((m) => m.isNotEmpty), isEmpty);
        },
      );

      test(
        '$name while the first load is slow, then a lock: the change is saved',
        () async {
          final store = SlowLoadStore(before);
          c = await scope(
            const Allowed(me),
            repo: repo,
            snap: snap,
            seen: seen,
            draftStore: store,
          );
          final done = edit(c.read(adminDraftsProvider));
          await pumpEventQueue();
          expect(
            store.loads,
            greaterThan(0),
            reason: 'setup: the load is on its way',
          );
          expect(store.saves, 0, reason: 'setup: nothing written yet');
          // Lock the store
          final locked = c.read(adminDraftsProvider).forget();
          await pumpEventQueue();
          // Finish the slow load
          store.gate.complete();
          await done;
          await locked;
          await pumpEventQueue();
          await Future<void>.delayed(const Duration(milliseconds: 700));
          expect(store.clears, 0);
          expect(store.saved, isNot(before));
          expect(
            store.saved['talk:c2'],
            'other',
            reason: 'the other draft is kept',
          );
          await checks[name]!(store, c.read(adminDraftsProvider));
        },
      );
    });
  });
}

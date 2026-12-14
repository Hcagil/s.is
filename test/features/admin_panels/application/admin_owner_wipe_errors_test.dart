// test/features/admin_panels/application/admin_owner_wipe_errors_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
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

/// Helper that builds a ProviderContainer with the required overrides
/// and returns the container together with the fake objects used.
Future<ProviderContainer> scope(
  SessionState initial, {
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  SpyAdminDraftStore? drafts,
  AdminPanelsController Function()? panels,
}) async {
  _Session.initial = initial;
  final overrides = <Override>[
    sessionControllerProvider.overrideWith(_Session.new),
    adminPanelsRepositoryProvider.overrideWithValue(repo),
    adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
    adminSnapshotStoreProvider.overrideWithValue(snap),
    adminSeenStoreProvider.overrideWithValue(seen),
  ];
  if (drafts != null) {
    overrides.add(adminDraftStoreProvider.overrideWithValue(drafts));
  }
  if (panels != null) {
    overrides.add(adminPanelsProvider.overrideWith(panels));
  }
  final c = ProviderContainer.test(overrides: overrides);
  // The wipe only locks panels that exist, so make them exist first.
  if (panels != null) c.listen(adminPanelsProvider, (_, _) {});
  // Listen to the wipe provider to trigger it.
  c.listen(adminOwnerWipeProvider, (_, _) {});
  // Wait for the session controller to finish building.
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

class _ThrowingForgetRepo extends FakeAdminRepository {
  @override
  Future<void> forget() async {
    forgetCalls++;
    throw StateError('boom');
  }
}

class _ThrowingSnapStore extends FakeAdminSnapshotStore {
  @override
  Future<void> clear() async {
    clearCalls++;
    throw StateError('boom');
  }
}

class _ThrowingSeenStore extends FakeAdminSeenStore {
  @override
  Future<void> clear() async {
    clearCalls++;
    throw StateError('boom');
  }
}

class _ThrowingDraftStore extends SpyAdminDraftStore {
  @override
  Future<void> clear() async {
    clears++;
    throw StateError('boom');
  }
}

class _LockThrows extends AdminPanelsController {
  static int calls = 0;
  @override
  bool lock() {
    calls++;
    throw StateError('boom');
  }
}

void main() {
  group('admin owner wipe: one failing step', () {
    late ProviderContainer c;
    late FakeAdminRepository repo;
    late FakeAdminSnapshotStore snap;
    late FakeAdminSeenStore seen;

    setUp(() async {
      repo = FakeAdminRepository();
      snap = FakeAdminSnapshotStore();
      seen = FakeAdminSeenStore();
    });

    test('forget throws', () async {
      final throwingRepo = _ThrowingForgetRepo();
      c = await scope(
        const Allowed(me),
        repo: throwingRepo,
        snap: snap,
        seen: seen,
        drafts: SpyAdminDraftStore(),
      );
      (c.read(sessionControllerProvider.notifier) as _Session).emit(
        const SignedOut(),
      );
      await pumpEventQueue();
      expect(throwingRepo.forgetCalls, 1);
      expect(snap.clearCalls, 1);
      expect(seen.clearCalls, 1);
      expect((c.read(adminDraftStoreProvider) as SpyAdminDraftStore).clears, 1);
    });

    test('snapshot clear throws', () async {
      final throwingSnap = _ThrowingSnapStore();
      c = await scope(
        const Allowed(me),
        repo: repo,
        snap: throwingSnap,
        seen: seen,
        drafts: SpyAdminDraftStore(),
      );
      (c.read(sessionControllerProvider.notifier) as _Session).emit(
        const SignedOut(),
      );
      await pumpEventQueue();
      expect(repo.forgetCalls, 1);
      expect(throwingSnap.clearCalls, 1);
      expect(seen.clearCalls, 1);
      expect((c.read(adminDraftStoreProvider) as SpyAdminDraftStore).clears, 1);
    });

    test('seen clear throws', () async {
      final throwingSeen = _ThrowingSeenStore();
      c = await scope(
        const Allowed(me),
        repo: repo,
        snap: snap,
        seen: throwingSeen,
        drafts: SpyAdminDraftStore(),
      );
      (c.read(sessionControllerProvider.notifier) as _Session).emit(
        const SignedOut(),
      );
      await pumpEventQueue();
      expect(repo.forgetCalls, 1);
      expect(snap.clearCalls, 1);
      expect(throwingSeen.clearCalls, 1);
      expect((c.read(adminDraftStoreProvider) as SpyAdminDraftStore).clears, 1);
    });

    test('drafts clear throws', () async {
      final throwingDrafts = _ThrowingDraftStore();
      c = await scope(
        const Allowed(me),
        repo: repo,
        snap: snap,
        seen: seen,
        drafts: throwingDrafts,
      );
      (c.read(sessionControllerProvider.notifier) as _Session).emit(
        const SignedOut(),
      );
      await pumpEventQueue();
      expect(repo.forgetCalls, 1);
      expect(snap.clearCalls, 1);
      expect(seen.clearCalls, 1);
      expect(throwingDrafts.clears, 1);
    });

    test('lock throws', () async {
      _LockThrows.calls = 0;
      c = await scope(
        const Allowed(me),
        repo: repo,
        snap: snap,
        seen: seen,
        drafts: SpyAdminDraftStore(),
        panels: _LockThrows.new,
      );
      (c.read(sessionControllerProvider.notifier) as _Session).emit(
        const SignedOut(),
      );
      await pumpEventQueue();
      expect(_LockThrows.calls, 1);
      expect(repo.forgetCalls, 1);
      expect(snap.clearCalls, 1);
      expect(seen.clearCalls, 1);
      expect((c.read(adminDraftStoreProvider) as SpyAdminDraftStore).clears, 1);
    });

    test('nothing escapes', () async {
      final throwingRepo = _ThrowingForgetRepo();
      final throwingSnap = _ThrowingSnapStore();
      final throwingSeen = _ThrowingSeenStore();
      final throwingDrafts = _ThrowingDraftStore();
      final thrownLock = _LockThrows.new;

      _LockThrows.calls = 0;
      final escaped = <Object>[];
      await runZonedGuarded(() async {
        c = await scope(
          const Allowed(me),
          repo: throwingRepo,
          snap: throwingSnap,
          seen: throwingSeen,
          drafts: throwingDrafts,
          panels: thrownLock,
        );
        (c.read(sessionControllerProvider.notifier) as _Session).emit(
          const SignedOut(),
        );
        await pumpEventQueue();
      }, (e, s) => escaped.add(e));

      expect(escaped, isEmpty);
      expect(_LockThrows.calls, 1);
      expect(throwingRepo.forgetCalls, 1);
      expect(throwingSnap.clearCalls, 1);
      expect(throwingSeen.clearCalls, 1);
      expect(throwingDrafts.clears, 1);
    });
  });
}

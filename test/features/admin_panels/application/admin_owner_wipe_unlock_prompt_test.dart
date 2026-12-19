// test/features/admin_panels/application/admin_owner_wipe_unlock_prompt_test.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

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
/// Accepts an optional [unlock] to replace the default FakeAdminUnlock.
Future<ProviderContainer> scope(
  SessionState initial, {
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  FakeAdminUnlock? unlock,
}) async {
  _Session.initial = initial;
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(unlock ?? FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(seen),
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
  group('owner wipe while unlock prompt is open', () {
    final states = [
      ('SignedOut', const SignedOut()),
      ('Denied', const Denied()),
      ('Replaced', const Replaced()),
    ];

    for (final (label, state) in states) {
      test(
        'owner wipe ($label) while the unlock prompt is open: the late unlock ok does not open the panels',
        () async {
          final repo = FakeAdminRepository()
            ..fetchQueue = [
              [
                snapRow(1, 1, items: [qItem('Q-1')]),
              ],
            ];
          final unlock = FakeAdminUnlock()
            ..hold = Completer<AdminUnlockResult>();
          final snap = FakeAdminSnapshotStore();
          final seen = FakeAdminSeenStore();

          final c = await scope(
            const Allowed(me),
            repo: repo,
            snap: snap,
            seen: seen,
            unlock: unlock,
          );

          // Listen to panels to keep state alive
          c.listen(adminPanelsProvider, (_, _) {});
          final opening = c.read(adminPanelsProvider.notifier).open('r');

          await pumpEventQueue();
          expect(unlock.calls, 1); // prompt is open

          // Emit the wipe state while unlock is pending
          (c.read(sessionControllerProvider.notifier) as _Session).emit(state);

          await pumpEventQueue();
          expect(repo.forgetCalls, 1);

          // Complete the unlock after the wipe
          unlock.hold!.complete(AdminUnlockResult.ok);
          await opening;
          await pumpEventQueue();

          expect(c.read(adminPanelsProvider).hasSnapshot, isFalse);
          expect(c.read(adminPanelsProvider).snapshot.questions, isEmpty);
        },
      );
    }
  });
}

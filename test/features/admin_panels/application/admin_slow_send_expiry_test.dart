import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import 'admin_fakes.dart';

/// The computer takes a message only when [gate] opens.
class HeldRepo extends FakeAdminRepository {
  Completer<void>? gate;

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final r = await super.send(message);
    await gate?.future;
    return r;
  }
}

void main() {
  test('N4: a send that takes over 3 minutes leaves one entry, not an old "Send again" beside it', () async {
    final repo = HeldRepo();
    var now = DateTime.utc(2026, 1, 1, 12);
    final c = ProviderContainer.test(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    c.listen(adminPanelsProvider, (_, _) {});
    final ctrl = c.read(adminPanelsProvider.notifier);
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5)],
    ];
    await ctrl.open('reason');
    await ctrl.refresh();
    expect(c.read(adminPanelsProvider).hasSnapshot, isTrue, reason: 'setup');
    repo.gate = Completer<void>();
    final sending = ctrl.answerQuestion('Q-1', 'a');
    await pumpEventQueue();
    now = now.add(const Duration(minutes: 3, seconds: 1));
    await ctrl.refresh();
    repo.gate!.complete();
    await sending;
    await pumpEventQueue();
    final answers = c.read(adminPanelsProvider).answers;
    expect(answers, hasLength(1));
    expect(answers.single.status, AdminAnswerStatus.sending);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/profile/application/profile_controller.dart';

import '../../support/fakes.dart';

void main() {
  test('sign-out while a retry runs throws nothing', () async {
    final fake = ProfileFake(latency: const Duration(milliseconds: 100))
      ..loadResult = const Err(NetworkFailure('no route to host'));
    final c = ProviderContainer.test(
      overrides: [profileRepositoryProvider.overrideWithValue(fake)],
    );
    c.listen(ownProfileProvider, (_, _) {});
    await expectLater(c.read(ownProfileProvider.future), throwsA(anything));
    fake.loadResult = null;
    final notifier = c.read(ownProfileProvider.notifier);
    final pending = notifier.retry();
    c.dispose();
    await expectLater(pending, completes);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });

  test('sign-out while a retryIfFailed runs throws nothing', () async {
    final fake = ProfileFake(latency: const Duration(milliseconds: 100))
      ..loadResult = const Err(NetworkFailure('no route to host'));
    final c = ProviderContainer.test(
      overrides: [profileRepositoryProvider.overrideWithValue(fake)],
    );
    c.listen(ownProfileProvider, (_, _) {});
    await expectLater(c.read(ownProfileProvider.future), throwsA(anything));
    fake.loadResult = null;
    final notifier = c.read(ownProfileProvider.notifier);
    final pending = Future<void>.sync(() async => notifier.retryIfFailed());
    c.dispose();
    await expectLater(pending, completes);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
}

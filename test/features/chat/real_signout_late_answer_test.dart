@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/profile/application/profile_controller.dart';

import '../../support/account_fakes.dart';
import '../../support/deleted_chat_rig.dart';

void main() {
  for (final road in ['scroll up', 'jump']) {
    test(
      'real sign-out: an old answer ($road) reaches nothing of the next member',
      () async {
        final backend = onePhoneTwoAccounts();
        backend.signedIn = heybana;
        final auth = SwitchingAuth(backend);
        final p = await startPhone([
          runtimeConfigProvider.overrideWithValue(
            const RuntimeConfig(
              supabaseUrl: 'https://x.supabase.co',
              supabasePublishableKey: 'k',
              googleWebClientId: 'c',
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          profileRepositoryProvider.overrideWithValue(SessionProfile(backend)),
        ]);
        await p.openC1();
        final held = p.chat.holdAround();
        final Future<Object?> asked = road == 'scroll up'
            ? p.messages.loadOlder()
            : p.messages.jumpToAround(p.chat.history['c1']![10]);
        await until(
          'asked',
          () => p.chat.calls.any((c) => c.startsWith('around:c1:')),
        );
        p.chat.history['c1'] = rows('bora', 3);
        final s = p.c.read(sessionControllerProvider.notifier);
        await s.signOut();
        await quiet();
        auth.chosen = cagilhay;
        await s.signIn();
        await until(
          'second in',
          () => p.c.read(currentUserIdProvider) == cagilhay,
        );
        await quiet();
        p.open('c1');
        await until('she sees her chat', () => p.shown().contains('bora 0'));
        held.complete();
        await asked;
        await quiet();
        await quiet();
        expect(await p.leftovers('zebrafish'), {
          'screen': 0,
          'store': 0,
          'search': 0,
        });
      },
    );
  }
}

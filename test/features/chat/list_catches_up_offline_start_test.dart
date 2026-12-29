// test/features/chat/list_catches_up_offline_start_test.dart

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../profile/settings_and_menu_test.dart' show config, maya;
import 'list_while_store_busy_screen_test.dart' show BusyList, texts;
import 'list_while_store_busy_test.dart' show conv, alice, carol;

import 'package:sis/core/failure.dart';

import '../../support/last_session_fakes.dart';
import '../../support/offline_auth.dart';
import '../../support/offline_net.dart' show Net;

import 'package:sis/features/auth/domain/session_state.dart';

import 'list_catches_up_after_network_test.dart' show Server, wait, shows, y;

Future<void> startApp(WidgetTester t, Server chat, Net net) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(OfflineAuth(net)),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(ProfileFake(profile: maya)),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        lastSessionStoreProvider.overrideWithValue(
          MemoryLastSessionStore(marker()),
        ),
        chatListSnapshotStoreProvider.overrideWithValue(
          BusyList()..busy = false,
        ),
      ],
      child: const SisApp(),
    ),
  );
}

Future<void> run(WidgetTester t, {required Duration? failAfter}) async {
  final net = Net()
    ..up = false
    ..failAfter = failAfter;
  final chat = Server()..down = true;
  chat.conversationsResult = Ok([
    conv('c1', alice, 'old'),
    conv('c2', carol, 'carol old'),
  ]);
  final states = <String>[];
  String state() {
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    final s = c.read(sessionControllerProvider);
    final v = s.value;
    return v is Allowed
        ? 'Allowed(confirmed: ${v.confirmed})'
        : '${v.runtimeType} loading=${s.isLoading}';
  }

  await startApp(t, chat, net);
  for (var i = 0; i < 7; i++) {
    await wait(t, 1);
    states.add(state());
  }
  final before = chat.calls.where((c) => c == 'conversations').length;
  expect(texts(t), contains('carol old'), reason: 'states: $states');
  chat.sentToMe('c2', 'carol new', 0);
  net.restore();
  chat.down = false;
  for (var i = 0; i < 20; i++) {
    await wait(t, 1);
    states.add(state());
  }
  final after = chat.calls.where((c) => c == 'conversations').length;
  printOnFailure('list reads offline=$before, after=$after; states: $states');
  shows(t, 'carol new');
  expect(y(t, 'carol new') < y(t, 'old'), isTrue);
  await t.pumpWidget(const SizedBox());
  await wait(t, 1);
}

void main() {
  testWidgets(
    'opened offline, the sign-in check fails at once: the list catches up',
    (t) async {
      await run(t, failAfter: const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'opened offline, the sign-in check never answers until the internet returns: the list catches up',
    (t) async {
      await run(t, failAfter: null);
    },
  );
}

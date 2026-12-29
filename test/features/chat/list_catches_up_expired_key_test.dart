// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/data/supabase_auth_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/core/failure.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/last_session_fakes.dart';

import 'package:sis/features/auth/domain/session_state.dart';

import '../profile/settings_and_menu_test.dart' show config, maya;
import 'list_while_store_busy_screen_test.dart' show BusyList, texts;
import 'list_while_store_busy_test.dart' show conv, alice, carol;
import 'list_catches_up_after_network_test.dart' show Server, wait, shows, y;

String b64(Map<String, Object?> m) =>
    base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');

String accessToken(Duration fromNow) =>
    '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'sub': 'u1', 'session_id': 'sess-1', 'aud': 'authenticated', 'role': 'authenticated', 'exp': DateTime.now().add(fromNow).millisecondsSinceEpoch ~/ 1000})}.x';

Map<String, Object?> sessionJson(Duration fromNow) => {
  'access_token': accessToken(fromNow),
  'token_type': 'bearer',
  'expires_in': 3600,
  'refresh_token': 'r1',
  'user': {
    'id': 'u1',
    'aud': 'authenticated',
    'created_at': '2026-01-01T00:00:00Z',
    'app_metadata': <String, Object?>{},
    'user_metadata': <String, Object?>{},
  },
};

class Door {
  bool down = true;
  final paths = <String>[];
}

MockClient server(Door door) => MockClient((r) async {
  door.paths.add('${r.method} ${r.url.path} down=${door.down}');
  if (door.down) throw http.ClientException('offline', r.url);
  final json = {'content-type': 'application/json'};
  if (r.url.path.endsWith('/auth/v1/token')) {
    return http.Response(
      jsonEncode(sessionJson(const Duration(hours: 1))),
      200,
      headers: json,
      request: r,
    );
  }
  if (r.url.path.endsWith('/rpc/activate_session_status')) {
    return http.Response('"active"', 200, headers: json, request: r);
  }
  return http.Response('[]', 200, headers: json, request: r);
});

Future<void> startApp(
  WidgetTester t,
  Server chat,
  SupabaseClient client,
) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(
            client,
            GoogleSignIn.instance,
            googleWebClientId: 'c',
            useNonce: false,
          ),
        ),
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
  final door = Door();
  final client = SupabaseClient(
    'http://supabase.test',
    'publishable-key',
    httpClient: server(door),
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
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

  final saved = jsonEncode(sessionJson(const Duration(hours: -2)));
  await client.auth.setInitialSession(saved);
  unawaited(
    client.auth.recoverSession(saved).then((_) {}, onError: (Object _) {}),
  );
  await startApp(t, chat, client);
  for (var i = 0; i < 7; i++) {
    await wait(t, 1);
    states.add(state());
  }
  final before = chat.calls.where((c) => c == 'conversations').length;
  expect(texts(t), contains('carol old'), reason: 'states: $states');
  chat.sentToMe('c2', 'carol new', 0);
  door.down = false;
  chat.down = false;
  for (var i = 0; i < 20; i++) {
    await wait(t, 1);
    states.add(state());
  }
  final after = chat.calls.where((c) => c == 'conversations').length;
  print(
    'expired key: reads offline=$before after=$after states=${states.toSet()} paths=${door.paths.toSet()}',
  );
  shows(t, 'carol new');
  expect(y(t, 'carol new') < y(t, 'old'), isTrue);
  await t.pumpWidget(const SizedBox());
  client.auth.stopAutoRefresh();
  unawaited(client.dispose());
  await wait(t, 1);
}

void main() {
  testWidgets(
    'opened offline with an expired access key: the list catches up',
    (t) async {
      await run(t, failAfter: const Duration(milliseconds: 300));
    },
  );
}

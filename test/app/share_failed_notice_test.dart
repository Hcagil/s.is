import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/features/chat/data/method_channel_share_intake.dart';

import '../support/fakes.dart';
import '../support/video_fakes.dart';

const _config = RuntimeConfig(
  supabaseUrl: 'https://x.supabase.co',
  supabasePublishableKey: 'k',
  googleWebClientId: 'c',
);

const _a = Member(userId: 'u1', displayName: 'Maya', tag: 'maya');

class _Session extends SessionController {
  _Session(this.first);
  final SessionState first;

  @override
  Future<SessionState> build() async => first;

  void put(SessionState s) => state = AsyncData(s);
  void loading() => state = const AsyncLoading<SessionState>();
}

Future<ProviderContainer> start(WidgetTester t, SessionState first) async {
  final session = _Session(first);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(_config),
        authRepositoryProvider.overrideWithValue(FakeAuth(session: true)),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(FakeChat()),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(ProfileFake()),
        sessionControllerProvider.overrideWith(() => session),
        shareIntakeProvider.overrideWithValue(MethodChannelShareIntake()),
      ],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  return ProviderScope.containerOf(t.element(find.byType(SisApp)));
}

Future<void> startWithAnswer(
  WidgetTester t,
  SessionState first,
  Map<String, dynamic> answer,
) async {
  const channel = MethodChannel('sis/share_intake');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'take') {
          return answer;
        }
        return null;
      });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  await start(t, first);
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('a share where nothing could be taken says Could not share', (
    t,
  ) async {
    await startWithAnswer(t, const Allowed(_a), {'items': <Object?>[]});
    expect(find.text('Could not share'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'control - a share that is taken shows the picker and no notice',
    (t) async {
      await startWithAnswer(t, const Allowed(_a), {
        'text': 'shared hello',
        'items': <Object?>[],
      });
      expect(find.byKey(const ValueKey('forward-page')), findsOneWidget);
      expect(find.text('Could not share'), findsNothing);
      expect(find.text('Some were not added'), findsNothing);
      expect(find.text('Only the first 10 were added'), findsNothing);
      await t.pump(const Duration(seconds: 5));
    },
  );
}

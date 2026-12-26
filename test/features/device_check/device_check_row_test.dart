import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/home/presentation/home_screen.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/profile/presentation/settings_screen.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

const config = RuntimeConfig(
  supabaseUrl: 'https://x.supabase.co',
  supabasePublishableKey: 'k',
  googleWebClientId: 'c',
);

const maya = OwnProfile(
  userId: 'u1',
  displayName: 'Maya Profile',
  tag: 'maya',
  onboardingDone: true,
);

const mayaAccount = Member(
  userId: 'u1',
  displayName: 'Maya Google',
  email: 'maya@mail.test',
);

List<Override> overrides({
  FakeAuth? auth,
  FakeUpdate? update,
  ProfileFake? profile,
  PushRegistryFake? push,
  AttachmentCacheFake? photos,
}) => [
  ...videoOverrides(),
  runtimeConfigProvider.overrideWithValue(config),
  authRepositoryProvider.overrideWithValue(
    auth ?? FakeAuth(session: true, member: mayaAccount),
  ),
  updateRepositoryProvider.overrideWithValue(update ?? FakeUpdate()),
  chatRepositoryProvider.overrideWithValue(FakeChat()),
  presenceRepositoryProvider.overrideWithValue(PresenceFake()),
  profileRepositoryProvider.overrideWithValue(
    profile ?? ProfileFake(profile: maya),
  ),
  pushSourceProvider.overrideWithValue(PushSourceFake()),
  pushRegistryProvider.overrideWithValue(push ?? PushRegistryFake()),
  attachmentCacheProvider.overrideWithValue(photos ?? AttachmentCacheFake()),
];

Future<void> pumpApp(
  WidgetTester t, {
  FakeAuth? auth,
  FakeUpdate? update,
  ProfileFake? profile,
  PushRegistryFake? push,
  AttachmentCacheFake? photos,
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides(
        auth: auth,
        update: update,
        profile: profile,
        push: push,
        photos: photos,
      ),
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  expect(find.byType(HomeScreen), findsOneWidget, reason: 'home did not open');
}

Finder byKey(String k) => find.byKey(ValueKey(k));

Future<void> openSettings(WidgetTester t) async {
  await t.tap(byKey('home-settings'));
  await t.pumpAndSettle();
  expect(find.byType(SettingsScreen), findsOneWidget);
}

class Tries implements DeviceTries {
  Tries(this.answer);
  final Future<bool> Function() answer;
  var asked = 0;
  @override
  Future<bool> allowed() {
    asked++;
    return answer();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<void> open(WidgetTester t, Tries tries) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [...overrides(), deviceTriesProvider.overrideWithValue(tries)],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  await openSettings(t);
  await t.pumpAndSettle();
}

void main() {
  group('device check row', () {
    testWidgets('shows row when allowed is true', (t) async {
      final tries = Tries(() async => true);
      await open(t, tries);
      expect(
        find.byKey(const ValueKey('settings-device-check')),
        findsOneWidget,
      );
      expect(find.text('Device check'), findsOneWidget);
      expect(tries.asked, greaterThanOrEqualTo(1));
    });

    testWidgets('does not show row when allowed is false', (t) async {
      final tries = Tries(() async => false);
      await open(t, tries);
      expect(find.byKey(const ValueKey('settings-device-check')), findsNothing);
      expect(tries.asked, greaterThanOrEqualTo(1));
    });

    testWidgets('does not show row when allowed throws', (t) async {
      final tries = Tries(() async => throw Exception('offline'));
      await open(t, tries);
      expect(find.byKey(const ValueKey('settings-device-check')), findsNothing);
      expect(tries.asked, greaterThanOrEqualTo(1));
      expect(t.takeException(), isNull);
    });

    testWidgets('does not show row when allowed never completes', (t) async {
      final completer = Completer<bool>();
      final tries = Tries(() => completer.future);
      await open(t, tries);
      expect(find.byKey(const ValueKey('settings-device-check')), findsNothing);
      expect(tries.asked, greaterThanOrEqualTo(1));
    });
  });
}

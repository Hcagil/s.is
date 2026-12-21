import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_chat_overrides.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/file_fakes.dart';
import '../../../support/video_fakes.dart';
import '../../../support/fakes.dart' show ChatFake;

import 'package:sis/features/admin_panels/presentation/admin_file_bubble.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

class _Fixed extends AdminFilesController {
  _Fixed(this.entries);
  final List<AdminFileEntry> entries;
  @override
  List<AdminFileEntry> build() => entries;
}

AdminFileEntry entry(
  String id, {
  required AdminFileDir dir,
  required AdminFileState state,
  String name = 'a.pdf',
  String? localPath,
}) => AdminFileEntry(
  id: id,
  dir: dir,
  name: name,
  size: 100,
  state: state,
  at: 1797508800,
  conv: 'c1',
  localPath: localPath,
  progress: state == AdminFileState.receiving ? 0.4 : null,
);

List<Override> baseOverrides(
  List<AdminFileEntry> es, {
  DeviceFilesFake? devices,
  ChatFake? chat,
}) => [
  ...videoOverrides(),
  sessionControllerProvider.overrideWith(_SignedIn.new),
  deviceFilesProvider.overrideWithValue(devices ?? DeviceFilesFake()),
  networkProbeProvider.overrideWithValue(ProbeFake(NetworkKind.wifi)),
  initialAutoDownloadProvider.overrideWithValue(const AutoDownloadSettings()),
  autoDownloadStoreProvider.overrideWithValue(AutoDownloadStoreFake()),
  adminFilesProvider.overrideWith(() => _Fixed(es)),
  if (chat != null) chatRepositoryProvider.overrideWithValue(chat),
];

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> mount(
  WidgetTester t,
  List<Override> overrides,
  Widget child, {
  List<NavigatorObserver> observers = const [],
}) async {
  final c = ProviderContainer(overrides: overrides);
  addTearDown(c.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: observers,
        home: Scaffold(body: child),
      ),
    ),
  );
  await frames(t);
}

class _Obs extends NavigatorObserver {
  int pushes = 0;
  @override
  void didPush(Route r, Route? p) {
    pushes++;
  }
}

void main() {
  testWidgets('T1 down video ready makes no storage call', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'clip.mp4',
      localPath: '/tmp/in/clip.mp4',
    );
    final chat = ChatFake();
    await mount(t, [
      ...baseOverrides([e], chat: chat),
      ...adminChatOverrides(),
    ], AdminFileBubble(entry: e));
    expect(find.byKey(const ValueKey('video-f1')), findsOneWidget);
    expect(chat.bytesRequests.isEmpty, true);
    expect(chat.thumbRequests.isEmpty, true);
    expect(chat.avatarRequests.isEmpty, true);
    expect(chat.urlRequests.isEmpty, true);
  });

  testWidgets('T2 same with state receiving', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.receiving,
      name: 'clip.mp4',
      localPath: null,
    );
    final chat = ChatFake();
    await mount(t, [
      ...baseOverrides([e], chat: chat),
      ...adminChatOverrides(),
    ], AdminFileBubble(entry: e));
    expect(find.byKey(const ValueKey('video-f1')), findsOneWidget);
    expect(chat.bytesRequests.isEmpty, true);
    expect(chat.thumbRequests.isEmpty, true);
    expect(chat.avatarRequests.isEmpty, true);
    expect(chat.urlRequests.isEmpty, true);
  });

  test('T3 attachmentBytes fails at once in Talk', () async {
    final chat = ChatFake();
    final c = ProviderContainer(
      overrides: [
        ...baseOverrides([], chat: chat),
        ...adminChatOverrides(),
      ],
    );
    addTearDown(c.dispose);
    c.listen(attachmentBytesProvider('c1/a.mp4'), (_, _) {});
    c.listen(attachmentThumbProvider('c1/a.mp4'), (_, _) {});
    c.listen(avatarBytesProvider('u1/a.png'), (_, _) {});
    await expectLater(
      c.read(attachmentBytesProvider('c1/a.mp4').future),
      throwsA(anything),
    );
    await expectLater(
      c.read(attachmentThumbProvider('c1/a.mp4').future),
      throwsA(anything),
    );
    await expectLater(
      c.read(avatarBytesProvider('u1/a.png').future),
      throwsA(anything),
    );
    expect(chat.bytesRequests.isEmpty, true);
    expect(chat.thumbRequests.isEmpty, true);
    expect(chat.avatarRequests.isEmpty, true);
  });

  testWidgets(
    'T4 no cancel button on a Talk video even while the chat queue holds that video',
    (WidgetTester t) async {
      final e = entry(
        'f1',
        dir: AdminFileDir.up,
        state: AdminFileState.sending,
        name: 'clip.mp4',
        localPath: '/tmp/out/clip.mp4',
      );
      final c = ProviderContainer(
        overrides: [
          ...baseOverrides([e]),
          ...adminChatOverrides(),
        ],
      );
      addTearDown(c.dispose);
      c.listen(videoProgressProvider, (_, _) {});
      c
          .read(videoProgressProvider.notifier)
          .set('f1', const VideoProgress(VideoStage.compressing));
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: sisTheme(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AdminFileBubble(entry: e)),
          ),
        ),
      );
      await frames(t);
      expect(find.byKey(const ValueKey('video-f1')), findsOneWidget);
      expect(find.byKey(const Key('video-cancel-f1')), findsNothing);
    },
  );

  testWidgets('T5 tapping an own sent image opens our viewer', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.up,
      state: AdminFileState.sent,
      name: 'pic.png',
      localPath: '/tmp/out/pic.png',
    );
    final devices = DeviceFilesFake();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    await t.tap(find.byKey(const ValueKey('file-f1')), warnIfMissed: false);
    await t.pump();
    await frames(t);
    expect(obs.pushes, greaterThan(0));
    expect(devices.opened, isEmpty);
  });
}

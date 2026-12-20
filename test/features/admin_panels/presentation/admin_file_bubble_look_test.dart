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
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_actions.dart';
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
  double? progress,
  AdminFileMeta? meta,
}) => AdminFileEntry(
  id: id,
  dir: dir,
  name: name,
  size: 100,
  state: state,
  at: 1797508800,
  conv: 'c1',
  localPath: localPath,
  progress: progress ?? (state == AdminFileState.receiving ? 0.4 : null),
  meta: meta,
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

class _FakeActions implements AdminFileActions {
  String? text = 'hello text';
  final reads = <String>[];
  final shares = <String>[];
  final saves = <({String path, String name})>[];
  @override
  Future<String?> readText(String path) async {
    reads.add(path);
    return text;
  }

  @override
  Future<bool> share(String path) async {
    shares.add(path);
    return true;
  }

  @override
  Future<bool> saveToDownloads(String path, String name) async {
    saves.add((path: path, name: name));
    return true;
  }
}

void main() {
  testWidgets('LK2 a photo uses the file card', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'photo.png',
      localPath: '/tmp/in/photo.png',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    expect(find.byKey(const ValueKey('file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-f1')), findsNothing);
  });

  testWidgets('LK4 a caption shows under the card', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'a.pdf',
      localPath: '/tmp/in/a.pdf',
      meta: AdminFileMeta(caption: 'Here is the report'),
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    final captionFinder = find.descendant(
      of: find.byKey(const ValueKey('admin-file-bubble-f1')),
      matching: find.text('Here is the report'),
    );
    expect(captionFinder, findsOneWidget);
    final captionDy = t.getTopLeft(find.text('Here is the report')).dy;
    final cardDy = t.getTopLeft(find.byKey(const ValueKey('file-f1'))).dy;
    expect(captionDy, greaterThan(cardDy));
  });

  testWidgets('LK5 sending shows progress', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.up,
      state: AdminFileState.sending,
      name: 'a.pdf',
      progress: 0.5,
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    final progressFinder = find.descendant(
      of: find.byKey(const ValueKey('admin-file-bubble-f1')),
      // The normal chat shows a ring or its pending tick while a file goes up.
      matching: find.byWidgetPredicate(
        (w) =>
            w.key == const ValueKey('file-ring-f1') ||
            w.key == const ValueKey('tick-f1'),
      ),
    );
    expect(progressFinder, findsWidgets);
  });

  testWidgets('LK7 receiving shows progress', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.receiving,
      name: 'a.pdf',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    final progressFinder = find.descendant(
      of: find.byKey(const ValueKey('admin-file-bubble-f1')),
      matching: find.byKey(const ValueKey('file-ring-f1')),
    );
    expect(progressFinder, findsWidgets);
  });

  testWidgets('LK8a hold a ready card shows Share and Save', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'a.pdf',
      localPath: '/tmp/in/a.pdf',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    await t.longPress(
      find.byKey(const ValueKey('file-f1')),
      warnIfMissed: false,
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await frames(t);
    expect(find.byKey(const ValueKey('admin-file-menu-share')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-file-menu-save')), findsOneWidget);
  });

  testWidgets('LK8b tap a ready .txt opens our text viewer', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'a.txt',
      localPath: '/tmp/in/a.txt',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    await t.tap(find.byKey(const ValueKey('file-f1')), warnIfMissed: false);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await frames(t);
    expect(actions.reads, ['/tmp/in/a.txt']);
    expect(devices.opened, isEmpty);
  });

  testWidgets('LK8c tap a ready .pdf opens a phone app', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'a.pdf',
      localPath: '/tmp/in/a.pdf',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    await t.tap(find.byKey(const ValueKey('file-f1')), warnIfMissed: false);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await frames(t);
    expect(devices.opened, ['/tmp/in/a.pdf']);
  });

  testWidgets('LK9 tap a received photo opens our viewer', (
    WidgetTester t,
  ) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      name: 'photo.png',
      localPath: '/tmp/in/photo.png',
    );
    final devices = DeviceFilesFake();
    final actions = _FakeActions();
    final obs = _Obs();
    await mount(
      t,
      [
        ...baseOverrides([e], devices: devices),
        ...adminChatOverrides(),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
      AdminFileBubble(entry: e),
      observers: [obs],
    );
    obs.pushes = 0;
    await t.tap(find.byKey(const ValueKey('file-f1')), warnIfMissed: false);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await frames(t);
    expect(obs.pushes, greaterThan(0));
    expect(devices.opened, isEmpty);
  });
}

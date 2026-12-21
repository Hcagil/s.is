import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/file_fakes.dart';
import '../../../support/video_fakes.dart';

import 'package:sis/features/admin_panels/presentation/admin_conversation_view.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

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

List<Override> baseOverrides(List<AdminFileEntry> es) => [
  ...videoOverrides(),
  sessionControllerProvider.overrideWith(_SignedIn.new),
  deviceFilesProvider.overrideWithValue(DeviceFilesFake()),
  networkProbeProvider.overrideWithValue(ProbeFake(NetworkKind.wifi)),
  initialAutoDownloadProvider.overrideWithValue(const AutoDownloadSettings()),
  autoDownloadStoreProvider.overrideWithValue(AutoDownloadStoreFake()),
  adminFilesProvider.overrideWith(() => _Fixed(es)),
];

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> mount(
  WidgetTester t,
  List<Override> overrides,
  Widget child,
) async {
  final c = ProviderContainer(overrides: overrides);
  addTearDown(c.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    ),
  );
  await frames(t);
}

void main() {
  final adminOverrides = [
    adminPanelsRepositoryProvider.overrideWithValue(FakeAdminRepository()),
    adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
    adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
    adminClockProvider.overrideWithValue(
      () => DateTime.fromMillisecondsSinceEpoch(
        testNowSeconds * 1000,
        isUtc: true,
      ),
    ),
    adminFileTransferProvider.overrideWithValue(FakeAdminFileTransfer()),
    adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
  ];

  testWidgets('V-sending shows AdminFileBubble', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.up,
      state: AdminFileState.sending,
      localPath: '/tmp/out/a.pdf',
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsNothing);
  });

  testWidgets('V-sent shows AdminFileBubble', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.up,
      state: AdminFileState.sent,
      localPath: '/tmp/out/a.pdf',
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsNothing);
  });

  testWidgets('V-receiving shows AdminFileBubble', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.receiving,
      localPath: null,
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsNothing);
  });

  testWidgets('V-ready shows AdminFileBubble', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
      localPath: '/tmp/in/a.pdf',
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsNothing);
  });

  testWidgets('V-failed shows AdminFileRow', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.failed,
      localPath: null,
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('admin-file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-f1')), findsNothing);
  });

  testWidgets('V-expired shows AdminFileRow', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.expired,
      localPath: null,
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('admin-file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-f1')), findsNothing);
  });

  testWidgets('V-updateNeeded shows AdminFileRow', (WidgetTester t) async {
    final e = entry(
      'f1',
      dir: AdminFileDir.down,
      state: AdminFileState.updateNeeded,
      localPath: null,
    );
    await mount(t, [
      ...baseOverrides([e]),
      ...adminOverrides,
    ], AdminConversationView(conv: 'c1', topic: 'T', onBack: () {}));
    expect(find.byKey(const ValueKey('admin-file-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-f1')), findsNothing);
  });
}

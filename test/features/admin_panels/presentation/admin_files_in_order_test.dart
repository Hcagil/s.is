import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_talk_composer.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/file_fakes.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

class TimedTransfer extends FakeAdminFileTransfer {
  /// How long each upload takes, by name.
  Map<String, int> ms = {};
  Set<String> fails = {};
  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    uploads.add((
      srcPath: srcPath,
      name: name,
      mime: mime,
      conv: conv,
      text: text,
    ));
    await Future<void>.delayed(Duration(milliseconds: ms[name]!));
    if (fails.contains(name)) return const Err(NetworkFailure('x'));
    return Ok(
      testPointer(
        dir: AdminFileDir.up,
        name: name,
        mime: mime,
        conv: conv,
        text: text,
      ),
    );
  }
}

/// Chooses the files of [ms] at once in the Talk box; returns the names in the order they reached the computer.
Future<List<Object?>> choose(
  WidgetTester tester,
  Map<String, int> ms, {
  Set<String> fails = const {},
}) async {
  final repo = FakeAdminRepository();
  var reads = 0;
  final transfer = TimedTransfer()
    ..ms = ms
    ..fails = fails;
  final devices = DeviceFilesFake(
    pickResult: FilePick(
      files: [
        for (final (i, name) in ms.keys.indexed)
          picked('$i', name: name, mime: 'image/png', size: 538000),
      ],
    ),
  );
  final container = ProviderContainer(
    overrides: [
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      // Every read is 1 ms later: the app makes a file's id from the time.
      adminClockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(
          testNowSeconds * 1000 + reads++,
          isUtc: true,
        ),
      ),
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
      deviceFilesProvider.overrideWithValue(devices),
    ],
  );
  container.listen(adminPanelsProvider, (_, _) {});
  container.listen(adminFilesProvider, (_, _) {});
  repo.fetchQueue = [
    [
      snapRow(
        1,
        1,
        cursor: 5,
        items: [
          AdminItem(
            id: 'dashboard',
            kind: 'dashboard',
            seq: 1,
            removed: false,
            fields: {
              'working': [],
              'sessions': [],
              'bridge_uid': '11111111-2222-4333-8444-555555555555',
            },
          ),
        ],
      ),
    ],
  ];
  await container.read(adminPanelsProvider.notifier).open('r');
  await container.read(adminPanelsProvider.notifier).refresh();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AdminTalkComposer(conv: 'c1'),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('admin-talk-attach')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.byKey(const ValueKey('attach-file')));
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    [for (final u in transfer.uploads) u.name],
    ms.keys.toList(),
    reason: 'setup: the uploads start as chosen',
  );
  final arrived = [
    for (final m in repo.sent)
      if (m['fileId'] != null) m['name'],
  ];
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
  container.dispose();
  return arrived;
}

void main() {
  testWidgets('the second file is ready first: they arrive as chosen', (
    tester,
  ) async {
    final result = await choose(tester, {'first.png': 1000, 'second.png': 200});
    expect(result, ['first.png', 'second.png']);
  });

  testWidgets(
    'three files, ready in the reverse order: they arrive as chosen',
    (tester) async {
      final result = await choose(tester, {
        'first.png': 1500,
        'second.png': 800,
        'third.png': 200,
      });
      expect(result, ['first.png', 'second.png', 'third.png']);
    },
  );

  testWidgets('the first file fails: the others arrive, in order', (
    tester,
  ) async {
    final result = await choose(
      tester,
      {'first.png': 1000, 'second.png': 600, 'third.png': 200},
      fails: {'first.png'},
    );
    expect(result, ['second.png', 'third.png']);
  });

  testWidgets('guard: ready in the chosen order: they arrive as chosen', (
    tester,
  ) async {
    final result = await choose(tester, {'first.png': 200, 'second.png': 1000});
    expect(result, ['first.png', 'second.png']);
  });
}

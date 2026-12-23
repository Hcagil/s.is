import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/file_fakes.dart' show AutoDownloadStoreFake;
import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';

AdminItem item(String id, {bool photo = true}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 2,
  removed: false,
  fields: {
    ...testPointer(
      name: photo ? 'shot.png' : 'Plan.pdf',
      mime: photo ? 'image/png' : 'application/pdf',
      conv: 'c1',
    ).toJson(),
    'kind': 'file',
    'v': 1,
    'media': photo ? 'image' : 'file',
    if (photo) 'w': 80,
    if (photo) 'h': 40,
  },
);

AdminRow fileRow({bool photo = true}) =>
    deltaRow(2, 2, cursor: 6, files: [item('f1', photo: photo)]);

final settings = AutoDownloadSettings.forPreset(AutoDownloadPreset.disabled);

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;
  late FakeAdminUnlock unlock;

  List<AdminFileEntry> entries() => c.read(adminFilesProvider);

  AdminPanelsController panels() => c.read(adminPanelsProvider.notifier);

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
    }
  }

  AdminItem dash = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
  );

  void start() {
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(store),
        initialAutoDownloadProvider.overrideWithValue(settings),
        autoDownloadStoreProvider.overrideWithValue(
          AutoDownloadStoreFake(settings),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    c.listen(adminFilesProvider, (_, _) {});
    ctrl = c.read(adminFilesProvider.notifier);
  }

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
    unlock = FakeAdminUnlock();
    start();
  });

  test(
    '1 photo is fetched at arrival, no conversation open, auto-download off',
    () async {
      repo.fetchQueue = [
        [
          snapRow(1, 1, cursor: 5, items: [dash]),
        ],
      ];
      await panels().open('r');
      await panels().refresh();
      expect(transfer.receives, isEmpty);
      repo.fetchQueue = [
        [fileRow()],
      ];
      await panels().refresh();
      await settle();
      expect(transfer.receives, hasLength(1));
      expect(entries().single.state, AdminFileState.ready);
    },
  );

  test(
    '1b PDF is fetched at arrival, no conversation open, auto-download off',
    () async {
      repo.fetchQueue = [
        [
          snapRow(1, 1, cursor: 5, items: [dash]),
        ],
      ];
      await panels().open('r');
      await panels().refresh();
      expect(transfer.receives, isEmpty);
      repo.fetchQueue = [
        [fileRow(photo: false)],
      ];
      await panels().refresh();
      await settle();
      expect(transfer.receives, hasLength(1));
      expect(entries().single.state, AdminFileState.ready);
    },
  );

  for (final photo in [true, false]) {
    final word = photo ? 'a photo' : 'a PDF';
    test(
      '2 $word that arrives while the panels were never unlocked is fetched',
      () async {
        repo.fetchQueue = [
          [
            snapRow(
              1,
              1,
              cursor: 5,
              items: [dash],
              files: [item('f1', photo: photo)],
            ),
          ],
        ];
        panels().startBackground();
        await settle();
        expect(
          c.read(adminPanelsProvider).hasSnapshot,
          isTrue,
          reason: 'setup: the message arrived',
        );
        expect(unlock.calls, 0, reason: 'setup: locked');
        expect(transfer.receives, hasLength(1));
        expect(entries().single.state, AdminFileState.ready);
        panels().stopBackground();
      },
    );

    test(
      '3 $word that arrives after the panels were locked again is fetched',
      () async {
        repo.fetchQueue = [
          [
            snapRow(1, 1, cursor: 5, items: [dash]),
          ],
        ];
        await panels().open('r');
        await panels().refresh();
        panels().lock();
        await settle();
        repo.fetchQueue = [
          [
            snapRow(
              2,
              2,
              snapId: 's2',
              cursor: 6,
              items: [dash],
              files: [item('f1', photo: photo)],
            ),
          ],
        ];
        panels().startBackground();
        await settle();
        expect(repo.fetchQueue, isEmpty, reason: 'setup: the message arrived');
        expect(unlock.calls, 1, reason: 'setup: still locked');
        expect(transfer.receives, hasLength(1));
        expect(entries().single.state, AdminFileState.ready);
        panels().stopBackground();
      },
    );
  }

  test(
    '4 a wipe while a photo is fetched leaves nothing and fetches nothing more',
    () async {
      repo.fetchQueue = [
        [
          snapRow(1, 1, cursor: 5, items: [dash]),
        ],
      ];
      await panels().open('r');
      await panels().refresh();
      expect(transfer.receives, isEmpty);
      repo.fetchQueue = [
        [fileRow()],
      ];
      transfer.receiveHold = Completer<Result<String>>();
      await panels().refresh();
      await settle();
      expect(transfer.receives, hasLength(1));
      await ctrl.wipe();
      transfer.receiveHold!.complete(const Ok('/tmp/in/late.png'));
      await settle();
      expect(entries(), isEmpty);
      expect(await store.load(), isEmpty);
      expect(transfer.wipes, 1);
      expect(transfer.receives, hasLength(1));
    },
  );

  test('5 a photo whose fetch was cut by the end of the app is fetched at the next start', () async {
    // First run
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash]),
      ],
    ];
    await panels().open('r');
    await panels().refresh();
    repo.fetchQueue = [
      [fileRow()],
    ];
    transfer.receiveHold = Completer<Result<String>>();
    await panels().refresh();
    await settle();
    expect(transfer.receives, hasLength(1));
    // Dispose container
    c.dispose();
    transfer.receiveHold = null;
    // New container
    start();
    // Second run
    repo.fetchQueue = [
      [
        snapRow(3, 3, snapId: 's3', cursor: 7, items: [dash]),
      ],
    ];
    await panels().open('r');
    await panels().refresh();
    await settle();
    expect(transfer.receives, hasLength(2));
    expect(entries().single.state, AdminFileState.ready);
    expect(entries().single.localPath, '/tmp/in/file.bin');
  });
}

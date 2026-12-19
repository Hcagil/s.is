import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/admin_panels/application/admin_chat_overrides.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../../support/file_fakes.dart';

class _Fixed extends AdminFilesController {
  _Fixed(this.entries);
  final List<AdminFileEntry> entries;
  @override
  List<AdminFileEntry> build() => entries;
}

ProviderContainer make(List<AdminFileEntry> es) {
  final c = ProviderContainer(
    overrides: [
      adminFilesProvider.overrideWith(() => _Fixed(es)),
      ...adminChatOverrides(),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('O1 stored path', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.ready,
      at: 1797508800,
      conv: 'c1',
      localPath: '/tmp/in/a.bin',
      progress: 0.0,
    );
    final c = make([entry]);

    final path = await c.read(
      storedFileProvider((id: 'f1', name: 'a.txt')).future,
    );
    expect(path, '/tmp/in/a.bin');
  });

  test('O2 thumb', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.ready,
      at: 1797508800,
      conv: 'c1',
      localPath: '/tmp/in/a.bin',
      progress: 0.0,
    );
    final c = make([entry]);

    final path = await c.read(
      storedFileProvider((id: 'f1', name: 'thumb.jpg')).future,
    );
    expect(path, isNull);
  });

  test('O3 unknown id', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.ready,
      at: 1797508800,
      conv: 'c1',
      localPath: '/tmp/in/a.bin',
      progress: 0.0,
    );
    final c = make([entry]);

    final path = await c.read(
      storedFileProvider((id: 'zz', name: 'a.txt')).future,
    );
    expect(path, isNull);
  });

  test('O4 not on phone', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.ready,
      at: 1797508800,
      conv: 'c1',
      localPath: null,
      progress: 0.0,
    );
    final c = make([entry]);

    final path = await c.read(
      storedFileProvider((id: 'f1', name: 'a.txt')).future,
    );
    expect(path, isNull);
  });

  test('O5 downloads map', () async {
    final entries = [
      AdminFileEntry(
        id: 'f1',
        dir: AdminFileDir.down,
        name: 'a.txt',
        size: 100,
        state: AdminFileState.receiving,
        at: 1797508800,
        conv: 'c1',
        localPath: null,
        progress: 0.4,
      ),
      AdminFileEntry(
        id: 'f2',
        dir: AdminFileDir.down,
        name: 'b.bin',
        size: 200,
        state: AdminFileState.ready,
        at: 1797508800,
        conv: 'c1',
        localPath: '/tmp/in/b.bin',
        progress: 0.9,
      ),
      AdminFileEntry(
        id: 'f3',
        dir: AdminFileDir.up,
        name: 'c.bin',
        size: 300,
        state: AdminFileState.sending,
        at: 1797508800,
        conv: 'c1',
        localPath: null,
        progress: 0.5,
      ),
    ];
    final c = make(entries);

    final map = c.read(fileDownloadsProvider);
    expect(map, {'f1': 0.4});
  });

  test('O6 start', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: 1797508800,
      conv: 'c1',
      localPath: null,
      progress: 0.4,
    );
    final c = make([entry]);

    final result = await c
        .read(fileDownloadsProvider.notifier)
        .start(fileMessage('f1'));
    expect(result, isNull);
    expect(c.read(fileDownloadsProvider), {'f1': 0.4});
  });

  test('O7 auto does nothing', () async {
    final entry = AdminFileEntry(
      id: 'f2',
      dir: AdminFileDir.down,
      name: 'b.bin',
      size: 200,
      state: AdminFileState.ready,
      at: 1797508800,
      conv: 'c1',
      localPath: '/tmp/in/b.bin',
      progress: 0.9,
    );
    final c = make([entry]);

    c.read(fileDownloadsProvider.notifier).auto(fileMessage('f2'));
    await Future<void>.delayed(Duration.zero);
    expect(c.read(fileDownloadsProvider), isEmpty);
  });

  test(
    'O8 thumb.jpg is null even when the entry itself is named thumb.jpg',
    () async {
      final c = make([
        AdminFileEntry(
          id: 'f1',
          dir: AdminFileDir.down,
          name: 'thumb.jpg',
          size: 100,
          state: AdminFileState.ready,
          at: 1797508800,
          conv: 'c1',
          localPath: '/tmp/in/thumb.jpg',
          progress: 0.0,
        ),
      ]);
      final path = await c.read(
        storedFileProvider((id: 'f1', name: 'thumb.jpg')).future,
      );
      expect(path, isNull);
    },
  );
}

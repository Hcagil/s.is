import 'package:flutter_test/flutter_test.dart';

import '../presentation/admin_file_harness.dart';

import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';

import 'admin_file_fakes.dart';

/// Builds an [AdminItem] with the given [id] and [meta] fields.
AdminItem metaItem(String id, Map<String, Object?> meta) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(exp: testNowSeconds + 86400).toJson(),
    'kind': 'file',
    'v': 1,
    ...meta,
  },
);

void main() {
  group('AdminFileMetaReceive', () {
    test('R1 meta kept after receive', () async {
      final h = FileHost();
      addTearDown(h.container.dispose);
      // Set the fake transfer to succeed with a file path.
      h.transfer.receiveResult = const Ok('/tmp/in/x.bin');

      await h.ctrl.ingest([
        metaItem('f1', {'caption': 'Hi', 'media': 'file', 'fileId': 'abc'}),
      ], bridgeUid: bridge);

      final entries = h.container.read(adminFilesProvider);
      expect(entries.length, 1);
      final entry = entries.first;
      expect(entry.state, AdminFileState.ready);
      expect(entry.pointer, isNull);
      final meta = entry.meta;
      expect(meta, isNotNull);
      expect(meta!.caption, 'Hi');
      expect(meta.media, 'file');
      expect(meta.fileId, 'abc');
    });

    test('R2 no meta stays empty', () async {
      final h = FileHost();
      addTearDown(h.container.dispose);
      h.transfer.receiveResult = const Ok('/tmp/in/x.bin');

      await h.ctrl.ingest([metaItem('f1', {})], bridgeUid: bridge);

      final entries = h.container.read(adminFilesProvider);
      expect(entries.length, 1);
      final entry = entries.first;
      expect(entry.state, AdminFileState.ready);
      expect(entry.pointer, isNull);
      final meta = entry.meta;
      expect(meta == null || meta.isEmpty, isTrue);
    });
  });
}

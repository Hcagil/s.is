import '../features/admin_panels/domain/admin_file.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/admin_file_rules.dart';
import '../features/admin_panels/domain/admin_item.dart';
import '../features/admin_panels/domain/admin_snapshot.dart';

const String _samplePath =
    '11111111-2222-4333-8444-555555555555/0123456789abcdef0123456789abcdef';
const String _sampleKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
const String _sampleDigest =
    '0000000000000000000000000000000000000000000000000000000000000000';

/// Sample file entries for the Admin Talk preview, ordered oldest to newest.
///
/// Each entry gets `at = now + 1000 * k`, where k counts up from 1 in
/// the order the entries are listed here.
List<AdminFileEntry> previewEntries(DateTime now) {
  final base = now.millisecondsSinceEpoch;
  var k = 0;
  int nextAt() {
    k += 1;
    return base + 1000 * k;
  }

  const readyNames = <String>[
    'note.txt',
    'readme.md',
    'report.pdf',
    'archive.bin',
    'broken.txt',
    'save-fails.txt',
  ];
  const failedNames = <String>['never-arrives.pdf', 'later-file.pdf'];

  final entries = <AdminFileEntry>[];

  for (final name in readyNames) {
    entries.add(
      AdminFileEntry(
        id: 'f-$name',
        dir: AdminFileDir.down,
        name: name,
        size: 2048,
        state: AdminFileState.ready,
        at: nextAt(),
        conv: 'c-1',
        localPath: '/preview/$name',
      ),
    );
  }

  for (final name in failedNames) {
    entries.add(
      AdminFileEntry(
        id: 'f-$name',
        dir: AdminFileDir.down,
        name: name,
        size: 2048,
        state: AdminFileState.failed,
        at: nextAt(),
        conv: 'c-1',
        pointer: previewPointer(name, now),
      ),
    );
  }

  entries.add(
    AdminFileEntry(
      id: 'm12v3',
      dir: AdminFileDir.down,
      name: 'mock12.zip',
      size: 2048,
      state: AdminFileState.ready,
      at: nextAt(),
      conv: 'c-1',
      localPath: '/preview/mock12.zip',
      preview: true,
      mock: 12,
      mockName: 'Pinning two messages',
      version: 3,
    ),
  );

  entries.add(
    AdminFileEntry(
      id: 'm13',
      dir: AdminFileDir.down,
      name: 'mock13.zip',
      size: 2048,
      state: AdminFileState.ready,
      at: nextAt(),
      conv: 'c-1',
      localPath: '/preview/mock13.zip',
      preview: true,
      mock: 13,
      mockName: 'Group colours',
    ),
  );

  entries.add(
    AdminFileEntry(
      id: 'm14v2',
      dir: AdminFileDir.down,
      name: 'mock14.zip',
      size: 2048,
      state: AdminFileState.ready,
      at: nextAt(),
      conv: 'c-1',
      localPath: '/preview/mock14.zip',
      preview: true,
      mock: 14,
      mockName: 'Quiet hours',
      version: 2,
      approved: true,
    ),
  );

  // Newer version of Mock 12. Hidden from c-1 on purpose.
  entries.add(
    AdminFileEntry(
      id: 'm12v4',
      dir: AdminFileDir.down,
      name: 'mock12.zip',
      size: 2048,
      state: AdminFileState.ready,
      at: nextAt(),
      conv: 'c-2',
      localPath: '/preview/mock12.zip',
      preview: true,
      mock: 12,
      mockName: 'Pinning two messages',
      version: 4,
    ),
  );

  return entries;
}

/// Sample Admin Talk snapshot for conversation c-1, with one owner
/// message item per entry in [ownerTexts].
AdminSnapshot previewSnapshot(List<String> ownerTexts) {
  final items = <AdminItem>[
    AdminItem(
      id: 'talk:c-1',
      kind: 'talk',
      seq: 1,
      removed: false,
      fields: <String, Object?>{
        'id': 'c-1',
        'conv': true,
        'topic': 'Files and mocks',
        'at': 1790000000,
        'unread': false,
        'waiting': 0,
      },
    ),
    AdminItem(
      id: 'talk:m-1',
      kind: 'talk',
      seq: 2,
      removed: false,
      fields: <String, Object?>{
        'id': 'm-1',
        'conv': 'c-1',
        'from': 'manager',
        'text': 'Here are the files and the mocks.',
        'at': 1790000001,
      },
    ),
    for (var i = 0; i < ownerTexts.length; i++)
      AdminItem(
        id: 'talk:o-$i',
        kind: 'talk',
        seq: 3 + i,
        removed: false,
        fields: <String, Object?>{
          'id': 'o-$i',
          'conv': 'c-1',
          'from': 'owner',
          'text': ownerTexts[i],
          'at': 1790000100 + i,
        },
      ),
  ];

  return AdminSnapshot.full(
    items,
    cursor: 10 + ownerTexts.length,
    truncated: false,
  );
}

/// Sample download pointer named [name], valid for one day from [now].
AdminFilePointer previewPointer(String name, DateTime now) {
  return AdminFilePointer(
    dir: AdminFileDir.down,
    path: _samplePath,
    key: _sampleKey,
    size: 100,
    csize: 116,
    digest: _sampleDigest,
    name: name,
    mime: 'application/octet-stream',
    exp: now.millisecondsSinceEpoch ~/ 1000 + 86400,
  );
}

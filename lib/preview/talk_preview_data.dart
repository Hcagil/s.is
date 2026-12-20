import '../features/admin_panels/domain/admin_file.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/admin_file_rules.dart';

int _ms(int minute) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, 9, minute).millisecondsSinceEpoch;
}

AdminFileEntry _down(
  String id,
  String name,
  int size,
  AdminFileState state,
  int minute, {
  String? path,
  double? progress,
  AdminFileMeta? meta,
}) => AdminFileEntry(
  id: id,
  dir: AdminFileDir.down,
  name: name,
  size: size,
  state: state,
  at: _ms(minute),
  conv: 'c-5',
  localPath: path,
  progress: progress,
  meta: meta,
);

AdminFileEntry _up(
  String id,
  String name,
  int size,
  AdminFileState state,
  int minute, {
  double? progress,
}) => AdminFileEntry(
  id: id,
  dir: AdminFileDir.up,
  name: name,
  size: size,
  state: state,
  at: _ms(minute),
  conv: 'c-5',
  progress: progress,
);

/// Fake Talk file entries for conversation 'c-5': one of every card state.
List<AdminFileEntry> previewFileEntries() => [
  _down(
    'm-100',
    'photo.png',
    184000,
    AdminFileState.ready,
    1,
    path: '/preview/photo.png',
    meta: const AdminFileMeta(media: 'image'),
  ),
  _down(
    'm-101',
    'clip.mp4',
    4200000,
    AdminFileState.ready,
    2,
    path: '/preview/clip.mp4',
    meta: const AdminFileMeta(media: 'video', durationMs: 12000),
  ),
  _down(
    'm-102',
    'report.pdf',
    2048,
    AdminFileState.ready,
    3,
    path: '/preview/report.pdf',
    meta: const AdminFileMeta(caption: 'Here is the report you asked for.'),
  ),
  _down(
    'm-103',
    'notes.txt',
    300,
    AdminFileState.ready,
    4,
    path: '/preview/notes.txt',
  ),
  _down(
    'm-104',
    'archive.zip',
    9000000,
    AdminFileState.receiving,
    5,
    progress: 0.4,
  ),
  // No media fields: the kind is guessed from the name.
  _down(
    'm-105',
    'movie.mp4',
    3000000,
    AdminFileState.ready,
    6,
    path: '/preview/movie.mp4',
  ),
  _down('m-106', 'broken.pdf', 5000, AdminFileState.failed, 7),
  _down('m-107', 'old.zip', 100, AdminFileState.expired, 8),
  _down('m-108', 'new.pdf', 700, AdminFileState.updateNeeded, 9),
  _up('u1766200000000001', 'from-phone.png', 51200, AdminFileState.sent, 10),
  _up(
    'u1766200000000002',
    'slides.pdf',
    800000,
    AdminFileState.sending,
    11,
    progress: 0.5,
  ),
  _up('u1766200000000003', 'draft.docx', 12000, AdminFileState.failed, 12),
];

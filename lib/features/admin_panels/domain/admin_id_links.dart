import 'admin_file_entry.dart';
import 'admin_marks.dart';
import 'admin_models.dart';

/// Matches admin question and mock ids such as Q-M-00573 or Mock-M-00005.
final _adminIdPattern = RegExp(
  r'(?<![\w\[/-])(?:Mock-M|Q(?:-[A-Za-z]+)+)-\d{5}(?![\w\]-])',
);

// shortcut: ids inside `code spans` are linked too, upgrade if that ever shows.
/// Replaces each id in [text] that is in [known] with a markdown link to itself.
String linkifyAdminIds(String text, Set<String> known) {
  return text.replaceAllMapped(_adminIdPattern, (m) {
    final id = m.group(0)!;
    return known.contains(id) ? '[$id]($id)' : id;
  });
}

/// Returns the ids a Talk text may link: every question that is not waiting
/// and is not in [sent], every [decided] one, plus the mock preview ids from
/// [files].
Set<String> adminLinkableIds({
  required Iterable<AdminQuestion> questions,
  required Set<String> sent,
  required Iterable<AdminFileEntry> files,
  Iterable<String> decided = const [],
}) {
  final ids = <String>{
    for (final q in questions)
      if (!q.waiting && !sent.contains(q.id)) q.id,
    ...decided,
  };
  for (final e in files) {
    if (e.opensPreview && e.mock != null) {
      ids.add('Mock-M-${adminMockNumber(e.mock!)}');
    }
  }
  return ids;
}

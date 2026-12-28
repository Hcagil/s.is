import 'admin_file_entry.dart';
import 'admin_marks.dart';
import 'admin_models.dart';

/// Matches admin question and mock ids such as Q-M-00001 or Mock-M-00005.
final _adminIdPattern = RegExp(
  r'(?<![\w\[/-])(?:Mock-M|Q(?:-[A-Za-z]+)+)-\d{5}(?![\w\]-])',
);

/// [id] as shown: its hyphens never break a line. Read out and copied plain.
String adminWholeId(String id) => id.replaceAll('-', '\u2011');

/// Whether [text] is one question or mock id and nothing else.
bool isAdminId(String text) =>
    _adminIdPattern.matchAsPrefix(text)?.end == text.length;

/// Task ids are never links, but must not break either.
final _taskIdPattern = RegExp(r'(?<![\w\[/-])T-[MCS]-\d{5}(?![\w\]-])');

/// Matches when the text so far ends inside a web address or a link target.
final _inTarget = RegExp(r'(?:://|\]\()\S*$');

// shortcut: ids inside `code spans` are linked too, upgrade if that ever shows.
/// Shows each id with non-breaking hyphens, and makes each id in [known] a
/// markdown link to the plain id.
String linkifyAdminIds(String text, [Set<String> known = const {}]) {
  final tasksWhole = text.replaceAllMapped(
    _taskIdPattern,
    (m) => _inTarget.hasMatch(m.input.substring(0, m.start))
        ? m[0]!
        : adminWholeId(m[0]!),
  );
  return tasksWhole.replaceAllMapped(_adminIdPattern, (m) {
    final id = m.group(0)!;
    final shown = id.replaceAll('-', '\u2011');
    if (known.contains(id)) {
      return '[$shown]($id)';
    }
    if (_inTarget.hasMatch(m.input.substring(0, m.start))) {
      return id;
    }
    return shown;
  });
}

/// Returns the ids a Talk text may link: every question (open or answered),
/// every [decided] one, plus the mock preview ids from [files].
Set<String> adminLinkableIds({
  required Iterable<AdminQuestion> questions,
  required Iterable<AdminFileEntry> files,
  Iterable<String> decided = const [],
}) {
  final ids = <String>{for (final q in questions) q.id, ...decided};
  for (final e in files) {
    if (e.opensPreview && e.mock != null) {
      ids.add('Mock-M-${adminMockNumber(e.mock!)}');
    }
  }
  return ids;
}

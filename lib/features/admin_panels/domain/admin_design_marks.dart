import 'dart:convert';

/// One subject of a design pack: its name and how many screens it has.
typedef AdminDesignSubject = ({String name, int screens});

const _open = '<script type="application/json" id="sis-marks">';
const _close = '</script>';
final _name = RegExp(r"^[A-Za-z][A-Za-z ,'-]{0,39}$");
final _marks = RegExp(r'^[rw-]+$');

/// The data block of a design pack's index.html (from the computer that sent
/// the pack, never from the running page), or null when anything is off.
List<AdminDesignSubject>? adminDesignSubjects(String indexHtml) {
  final start = indexHtml.indexOf(_open);
  if (start == -1 || indexHtml.lastIndexOf(_open) != start) return null;
  final end = indexHtml.indexOf(_close, start + _open.length);
  if (end == -1) return null;
  final body = indexHtml.substring(start + _open.length, end);
  if (body.length > 4000) return null;

  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic> ||
      decoded.length != 2 ||
      decoded['v'] != 1) {
    return null;
  }
  final subjects = decoded['subjects'];
  if (subjects is! List || subjects.isEmpty || subjects.length > 40) {
    return null;
  }

  final result = <AdminDesignSubject>[];
  final seen = <String>{};
  for (final item in subjects) {
    if (item is! List || item.length != 2) return null;
    final name = item[0];
    final screens = item[1];
    if (name is! String || !_name.hasMatch(name) || !seen.add(name)) {
      return null;
    }
    if (screens is! int || screens < 1 || screens > 200) return null;
    result.add((name: name, screens: screens));
  }
  return result;
}

/// Whether [marks] is one mark per screen: r, w or - (not marked).
bool adminDesignMarksOk(String marks, int screens) =>
    marks.length == screens && _marks.hasMatch(marks);

/// The line sent to the manager, built from the pack's name and numbers only.
String adminDesignMarksText(String name, String marks) {
  final wrong = [
    for (var i = 0; i < marks.length; i++)
      if (marks[i] == 'w') i + 1,
  ];
  final right = 'r'.allMatches(marks).length;
  if (wrong.isEmpty) return '$name: $right right, none wrong';
  final word = wrong.length == 1 ? 'screen' : 'screens';
  return '$name: $right right, ${wrong.length} wrong ($word ${wrong.join(', ')})';
}

/// The start of every store key of one mock's marks.
String adminDesignMarksPrefix(int mock, {bool sent = false}) =>
    '${sent ? 'marks-sent' : 'marks'}:$mock:';

/// The store key of one subject's marks, per mock version. A file without a
/// version has its own key ([entryId]), shared with no other.
String adminDesignMarksKey(
  int mock,
  int? version,
  int subject, {
  required String entryId,
  bool sent = false,
}) =>
    '${adminDesignMarksPrefix(mock, sent: sent)}${version ?? 'id-$entryId'}:$subject';

/// What is added after `#` to the page's address so it shows the marks again.
String adminDesignMarksFragment(Map<int, String> marks) {
  final subjects = marks.keys.toList()..sort();
  return 'sis=${[for (final s in subjects) '$s.${marks[s]}'].join(',')}';
}

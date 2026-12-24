import 'admin_file_entry.dart';
import 'admin_snapshot.dart';

/// A tab's item ids; talk counts only messages not written by the owner.
Map<String, Set<String>> adminTabIds(AdminSnapshot s) {
  return {
    'talk': {
      for (final msg in s.messages)
        if (msg.from != 'owner') msg.id,
    },
    'questions': {for (final q in s.questions) q.id},
    'tasks': {for (final t in s.tasks) t.id},
  };
}

/// How many items on each tab are not seen yet; talk counts conversations with unread manager messages (the computer's `seen`/`mat`, plus what this phone [readUpto]).
Map<String, int> adminNewCounts(
  AdminSnapshot s,
  Map<String, Set<String>>? seen, [
  Map<String, int> readUpto = const {},
]) {
  if (seen == null) return {};
  return {
    for (final e in adminTabIds(s).entries)
      e.key: e.key == 'talk'
          ? s.conversations.where((c) => c.isUnread(readUpto[c.id] ?? 0)).length
          : e.value.difference(seen[e.key] ?? const {}).length,
  };
}

/// The ids of the tab buttons in the order the owner set (the bar button ids
/// 0..5). Kept in the seen map under 'bar' (shortcut: a Set keeps its insertion
/// order, so no new store; upgrade when the bar needs more than an order).
const adminBarIds = [0, 1, 2, 3, 4, 5];

List<int> adminBarOrder(Map<String, Set<String>>? seen) {
  final saved = [
    for (final x in seen?['bar'] ?? const <String>{})
      if (int.tryParse(x) case final n? when adminBarIds.contains(n)) n,
  ];
  return [...saved, ...adminBarIds.where((n) => !saved.contains(n))];
}

/// The seen mark of one mock: its entry and version (a new version is not seen).
String adminMockMark(AdminFileEntry e) => '${e.id}#${e.version ?? 0}';

/// Approved on this phone, or [listed] by the computer at this version or a newer
/// one. A mock without a version is older than every version.
bool adminMockIsApproved(AdminFileEntry e, Map<int, int> listed) {
  if (e.approved) return true;
  final upTo = listed[e.mock];
  final version = e.version;
  return upTo != null && (version == null || version <= upTo);
}

/// How many mocks in [entries] are neither seen nor approved (the Mock button's number).
int adminNewMockCount(
  Iterable<AdminFileEntry> entries,
  Map<String, Set<String>>? seen, {
  Map<int, int> approved = const {},
}) {
  if (seen == null) return 0;
  final done = seen['mock'] ?? const <String>{};
  return entries
      .where((e) => e.opensPreview && e.mock != null && e.mockName != null)
      .where((e) => !done.contains(adminMockMark(e)))
      .where((e) => !adminMockIsApproved(e, approved))
      .length;
}

/// The newest preview file of mock [n], or null.
AdminFileEntry? adminNewestPreview(Iterable<AdminFileEntry> files, int n) {
  AdminFileEntry? newest;
  for (final e in files) {
    if (e.opensPreview && e.mock == n && (newest == null || e.at > newest.at)) {
      newest = e;
    }
  }
  return newest;
}

/// A mock number as the phone shows it: 5 digits (the "Mock-M-00001" form).
String adminMockNumber(int n) => n.toString().padLeft(5, '0');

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

/// Whether [a] was sent after [b] (the computer's send number, else the time).
bool adminSentAfter(AdminFileEntry a, AdminFileEntry b) {
  final sa = a.seq;
  final sb = b.seq;
  if (sa != null && sb != null && sa != sb) return sa > sb;
  return a.at > b.at;
}

/// A newer version of [e]'s mock is known, on this phone or not.
bool adminMockSuperseded(Iterable<AdminFileEntry> files, AdminFileEntry e) =>
    files.any((o) => o.isMock && o.mock == e.mock && adminSentAfter(o, e));

/// [versions] (mock number -> newest version) covers this entry. A mock without
/// a version is older than every version.
bool adminMockUpTo(AdminFileEntry e, Map<int, int> versions) {
  final upTo = versions[e.mock];
  final version = e.version;
  return upTo != null && (version == null || version <= upTo);
}

/// The computer started shipping this mock: the approval can no longer be taken back.
bool adminMockIsShipping(AdminFileEntry e, Map<int, int> shipping) =>
    adminMockUpTo(e, shipping);

/// Shipping counts as approved. Otherwise a take-back hides the approval;
/// without one, approved on this phone or [listed] by the computer.
bool adminMockIsApproved(
  AdminFileEntry e,
  Map<int, int> listed, [
  Map<int, int> shipping = const {},
]) {
  if (adminMockIsShipping(e, shipping)) return true;
  if (e.takeBack != AdminTakeBack.none) return false;
  return e.approved || adminMockUpTo(e, listed);
}

/// The entry after the computer's list was seen: a take-back stops hiding the
/// list once the computer listed the version and then stopped, or when the
/// computer says it took back exactly this version and no longer lists it
/// ([takenBack]).
AdminFileEntry adminMockSettle(
  AdminFileEntry e,
  Map<int, int> listed, [
  Map<int, int> takenBack = const {},
  Set<String> takenBackIds = const {},
]) {
  // The computer took back exactly this approval message.
  if (e.approved && takenBackIds.contains(e.approvalId)) {
    return e.copyWith(approved: false);
  }
  if (e.takeBack == AdminTakeBack.sent &&
      e.version != null &&
      takenBack[e.mock] == e.version &&
      !adminMockUpTo(e, listed)) {
    return e.copyWith(takeBack: AdminTakeBack.none);
  }
  if (e.takeBack == AdminTakeBack.sent && adminMockUpTo(e, listed)) {
    return e.copyWith(takeBack: AdminTakeBack.listed);
  }
  if (e.takeBack == AdminTakeBack.listed && !adminMockUpTo(e, listed)) {
    return e.copyWith(takeBack: AdminTakeBack.none);
  }
  return e;
}

/// How many mocks in [entries] are neither seen nor approved (the Mock button's number).
int adminNewMockCount(
  Iterable<AdminFileEntry> entries,
  Map<String, Set<String>>? seen, {
  Map<int, int> approved = const {},
  Map<int, int> shipping = const {},
}) {
  if (seen == null) return 0;
  final done = seen['mock'] ?? const <String>{};
  return entries
      .where((e) => e.opensPreview && e.mock != null && e.mockName != null)
      .where((e) => !adminMockSuperseded(entries, e))
      .where((e) => !done.contains(adminMockMark(e)))
      .where((e) => !adminMockIsApproved(e, approved, shipping))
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

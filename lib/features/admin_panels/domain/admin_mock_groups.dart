import 'admin_file_entry.dart';
import 'admin_marks.dart';
import 'admin_models.dart';

/// Where one mock stands on the Mocks page.
enum AdminMockState { toCheck, changing, approved }

AdminMockState adminMockState(
  AdminFileEntry e, {
  Map<int, int> listed = const {},
  Map<int, int> shipping = const {},
  Map<int, int> changing = const {},
}) {
  if (adminMockIsApproved(e, listed, shipping)) return AdminMockState.approved;
  if (adminMockUpTo(e, changing)) return AdminMockState.changing;
  return AdminMockState.toCheck;
}

/// One card per topic, in the order of each topic's first entry in
/// [newestFirst]; a topic not in [adminQuestionTopics] is 'other'.
List<(String, List<AdminFileEntry>)> adminMockCards(
  List<AdminFileEntry> newestFirst,
  Map<int, String> topics,
) {
  final cards = <String, List<AdminFileEntry>>{};
  for (final e in newestFirst) {
    final topic = topics[e.mock];
    final key = adminQuestionTopics.contains(topic) ? topic! : 'other';
    (cards[key] ??= []).add(e);
  }
  return [for (final c in cards.entries) (c.key, c.value)];
}

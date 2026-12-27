import '../domain/admin_dashboard.dart';
import '../domain/admin_mock_groups.dart';
import '../domain/admin_models.dart';

/// What the owner left open in each admin panel while looking at another
/// panel. The panels screen owns one and passes it to each view. It is
/// forgotten when the panels close or lock.
final class AdminKeptPages {
  /// The open conversation id, or null for the list.
  String? conversation;

  /// How far the open conversation is scrolled up from its newest end.
  double place = 0;

  /// The open task id, or null.
  String? task;

  /// The Tasks page shows the other tasks (true) or what waits for him (false).
  bool allTasks = false;

  /// Task stages opened with "Show all".
  final Set<AdminTaskGroup> taskShowAll = {};

  /// True once the opening part of Tasks was picked: it is picked only once.
  bool taskPartChosen = false;

  /// The open card id, or null for the list.
  String? card;

  /// The Mocks button chosen: a state, or null = All.
  AdminMockState? mockFilter;

  /// True once the opening button of Mocks was picked: it is picked only once.
  bool mockFilterChosen = false;

  /// The question group shown; null = All.
  AdminQuestionGroup? group;

  /// True once the opening group was picked: it is picked only once.
  bool groupChosen = false;
}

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

  /// The open card id, or null for the list.
  String? card;

  /// The question group shown; null = All.
  AdminQuestionGroup? group;

  /// True once the opening group was picked: it is picked only once.
  bool groupChosen = false;
}

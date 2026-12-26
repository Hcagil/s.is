import 'package:intl/intl.dart';

import '../../../core/date_label.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/message.dart';

/// Today or Yesterday, else null.
String? _nearDay(AppLocalizations l, DateTime at, DateTime now) {
  if (isSameLocalDay(at, now)) return l.dayChipToday;
  final n = now.toLocal();
  if (isSameLocalDay(at, DateTime(n.year, n.month, n.day - 1))) {
    return l.dayChipYesterday;
  }
  return null;
}

/// The short date on every page: "18 Dec", with the year in another year.
String adminShortDate(AppLocalizations l, DateTime at, DateTime now) {
  final local = at.toLocal();
  return DateFormat(
    local.year == now.toLocal().year ? 'd MMM' : 'd MMM y',
    l.localeName,
  ).format(local);
}

/// The day line text: Today, Yesterday, else the short date.
String adminDayLabel(AppLocalizations l, DateTime at, DateTime now) =>
    _nearDay(l, at, now) ?? adminShortDate(l, at, now);

/// The time on a conversation row: the clock today, Yesterday, else the short date ("18 Dec", with the year in another year).
String adminListTime(AppLocalizations l, DateTime at, DateTime now) =>
    isSameLocalDay(at, now) ? clockTime(at) : adminDayLabel(l, at, now);

/// A question's date and time ("Today 14:05", "18 Dec 09:12"); null when the
/// computer sent no time (0).
String? adminQuestionTime(AppLocalizations l, int atSeconds, DateTime now) {
  if (atSeconds == 0) return null;
  final at = DateTime.fromMillisecondsSinceEpoch(atSeconds * 1000);
  return '${adminDayLabel(l, at, now)} ${clockTime(at)}';
}

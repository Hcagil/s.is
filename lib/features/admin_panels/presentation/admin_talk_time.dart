import 'package:intl/intl.dart';

import '../../../core/date_label.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/message.dart';

/// The day line text: Today, Yesterday, "18 Dec", or "18 Dec 2025" in another year.
String adminDayLabel(AppLocalizations l, DateTime at, DateTime now) {
  final local = at.toLocal();
  final nowL = now.toLocal();
  if (isSameLocalDay(at, now)) return l.dayChipToday;
  final yesterday = DateTime(nowL.year, nowL.month, nowL.day - 1);
  if (isSameLocalDay(at, yesterday)) return l.dayChipYesterday;
  if (local.year == nowL.year) {
    return DateFormat('d MMM', l.localeName).format(local);
  }
  return DateFormat('d MMM y', l.localeName).format(local);
}

/// The time on a conversation row: the clock today, else the day label.
String adminListTime(AppLocalizations l, DateTime at, DateTime now) =>
    isSameLocalDay(at, now) ? clockTime(at) : adminDayLabel(l, at, now);

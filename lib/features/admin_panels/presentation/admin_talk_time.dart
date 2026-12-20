import 'package:intl/intl.dart';

import '../../../core/date_label.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/message.dart';
import '../../chat/presentation/day_chip.dart';

/// Today or Yesterday, else null.
String? _nearDay(AppLocalizations l, DateTime at, DateTime now) {
  if (isSameLocalDay(at, now)) return l.dayChipToday;
  final n = now.toLocal();
  if (isSameLocalDay(at, DateTime(n.year, n.month, n.day - 1))) {
    return l.dayChipYesterday;
  }
  return null;
}

/// The day line text: Today, Yesterday, else the main chat's long form ("December 18", with the year in another year).
String adminDayLabel(AppLocalizations l, DateTime at, DateTime now) =>
    _nearDay(l, at, now) ?? dayChipLabel(l, at, now);

/// The time on a conversation row: the clock today, Yesterday, else the short date ("18 Dec", with the year in another year).
String adminListTime(AppLocalizations l, DateTime at, DateTime now) {
  if (isSameLocalDay(at, now)) return clockTime(at);
  final near = _nearDay(l, at, now);
  if (near != null) return near;
  final local = at.toLocal();
  return DateFormat(
    local.year == now.toLocal().year ? 'd MMM' : 'd MMM y',
    l.localeName,
  ).format(local);
}

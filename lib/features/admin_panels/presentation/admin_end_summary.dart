import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';

/// The words of the Questions end page: they say only what is true.
class AdminEndSummary extends StatelessWidget {
  const AdminEndSummary({
    super.key,
    required this.ready,
    required this.sending,
    required this.sent,
    required this.open,
    required this.sendList,
  });

  /// Answered, not sent.
  final int ready;

  /// Sent from the phone, no result yet.
  final int sending;

  /// Confirmed by the computer.
  final int sent;

  /// Not answered.
  final int open;

  /// The unsent groups with their Send; shown only while [ready] > 0.
  final Widget sendList;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    final text = Theme.of(context).textTheme;

    final total = ready + sending + sent + open;
    final done = ready == 0 && sending == 0 && open == 0 && sent > 0;

    final String title;
    final String? line;
    if (ready > 0) {
      final a = ready + sending + sent;
      title = a >= total
          ? l.adminAllAnsweredTitle(total)
          : l.adminSomeAnsweredTitle(a, total);
      line = l.adminAllAnsweredHint;
    } else if (sending > 0) {
      title = l.adminAnswerSending;
      line = null;
    } else if (done) {
      title = l.adminQuestionsAllSent(sent);
      line = l.adminEndNothingElse;
    } else if (sent > 0) {
      title = l.adminEndAnswersSent(sent);
      line = l.adminEndStillOpen(open);
    } else {
      title = l.adminSomeAnsweredTitle(0, total);
      line = l.adminEndNothingSent;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (done) ...[
          Icon(Icons.check_circle_outline_rounded, size: 56, color: t.brand),
          const SizedBox(height: 16),
        ],
        Text(
          title,
          key: const ValueKey('admin-questions-all-title'),
          textAlign: TextAlign.center,
          style: text.titleLarge,
        ),
        if (line != null) ...[
          const SizedBox(height: 12),
          Text(
            line,
            key: done ? const ValueKey('admin-end-all-sent') : null,
            textAlign: TextAlign.center,
            style: TextStyle(color: t.muted),
          ),
        ],
        if (ready > 0) ...[const SizedBox(height: 16), sendList],
      ],
    );
  }
}

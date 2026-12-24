import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

/// The four group chips above the Questions list; null = All. One choice at a
/// time.
class AdminQuestionFilters extends StatelessWidget {
  const AdminQuestionFilters({
    super.key,
    required this.selected,
    required this.counts,
    required this.onSelected,
  });

  final AdminQuestionGroup? selected;

  /// Questions still to answer per group; All shows their sum.
  final Map<AdminQuestionGroup, int> counts;
  final ValueChanged<AdminQuestionGroup?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget chip(AdminQuestionGroup? group, String key, String label) =>
        ChoiceChip(
          key: ValueKey('admin-questions-filter-$key'),
          label: Text(label),
          selected: selected == group,
          // Colour alone shows the choice: a tick would change the width.
          showCheckmark: false,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: (_) => onSelected(group),
        );
    int n(AdminQuestionGroup g) => counts[g] ?? 0;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip(
          AdminQuestionGroup.urgent,
          'urgent',
          l.adminQuestionsUrgent(n(AdminQuestionGroup.urgent)),
        ),
        chip(
          AdminQuestionGroup.job,
          'job',
          l.adminQuestionsJobWaiting(n(AdminQuestionGroup.job)),
        ),
        chip(
          AdminQuestionGroup.noRush,
          'norush',
          l.adminQuestionsNoRush(n(AdminQuestionGroup.noRush)),
        ),
        chip(
          null,
          'all',
          l.adminQuestionsAll(counts.values.fold(0, (a, b) => a + b)),
        ),
      ],
    );
  }
}

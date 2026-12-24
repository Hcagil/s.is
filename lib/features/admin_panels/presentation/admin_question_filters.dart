import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

/// One group button of the admin panels (Questions, Tasks).
Widget adminGroupChip({
  required String key,
  required String label,
  required bool selected,
  required VoidCallback onTap,
}) => ChoiceChip(
  key: ValueKey(key),
  label: Text(label, style: const TextStyle(fontSize: 13, height: 20 / 13)),
  selected: selected,
  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
  labelPadding: EdgeInsets.zero,
  // Colour alone shows the choice: a tick would change the width.
  showCheckmark: false,
  materialTapTargetSize: MaterialTapTargetSize.padded,
  onSelected: (_) => onTap(),
);

/// The four group chips above the Questions list; they go on to a second line
/// when they do not fit. null = All. One choice at a time.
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
        adminGroupChip(
          key: 'admin-questions-filter-$key',
          label: label,
          selected: selected == group,
          onTap: () => onSelected(group),
        );
    int n(AdminQuestionGroup g) => counts[g] ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 5,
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
      ),
    );
  }
}

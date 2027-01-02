import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

/// The space above a drawn group button inside its 48 touch area.
double _spaceAbove(BuildContext context) =>
    math.max(0, (34 - MediaQuery.textScalerOf(context).scale(20)) / 2);

/// One group button of the admin panels (Questions, Tasks). [draftLabel],
/// when set, puts the send arrow on its corner and is what a screen reader says.
Widget adminGroupChip(
  BuildContext context, {
  required String key,
  required String label,
  required bool selected,
  required VoidCallback onTap,
  String? draftLabel,
}) {
  // Always a Stack: nothing is rebuilt or moves when the arrow comes or goes.
  return Semantics(
    label: draftLabel,
    button: draftLabel == null ? null : true,
    selected: draftLabel == null ? null : selected,
    onTap: draftLabel == null ? null : onTap,
    excludeSemantics: draftLabel != null,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Builder(
          builder: (chipContext) {
            // In a sideways row the chosen chip is brought fully into view.
            if (selected) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (chipContext.mounted &&
                    Scrollable.maybeOf(chipContext)?.axisDirection ==
                        AxisDirection.right) {
                  Scrollable.ensureVisible(
                    chipContext,
                    alignmentPolicy:
                        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                  );
                }
              });
            }
            return ChoiceChip(
              key: ValueKey(key),
              label: Text(label),
              selected: selected,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              labelPadding: EdgeInsets.zero,
              // Colour alone shows the choice: a tick would change the width.
              showCheckmark: false,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => onTap(),
              selectedColor: Theme.of(chipContext).colorScheme.primary,
              labelStyle: selected
                  ? TextStyle(
                      color: Theme.of(chipContext).colorScheme.onPrimary,
                    )
                  : null,
            );
          },
        ),
        if (draftLabel != null)
          Positioned(
            top: _spaceAbove(context) - 10,
            right: -8,
            child: const IgnorePointer(child: _DraftMark()),
          ),
      ],
    ),
  );
}

/// The arrow of the Send button: an answer is chosen but not sent yet.
class _DraftMark extends StatelessWidget {
  const _DraftMark();

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    return Container(
      key: const ValueKey('admin-draft-mark'),
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.text,
        border: Border.all(color: t.background, width: 1.5),
      ),
      child: Icon(Icons.send_rounded, size: 10, color: t.background),
    );
  }
}

/// The four group chips above the Questions list; they go on to a second line
/// when they do not fit. null = All. One choice at a time.
class AdminQuestionFilters extends StatelessWidget {
  const AdminQuestionFilters({
    super.key,
    required this.selected,
    required this.counts,
    required this.drafts,
    required this.onSelected,
  });

  final AdminQuestionGroup? selected;

  /// Questions still to answer per group; All shows their sum.
  final Map<AdminQuestionGroup, int> counts;

  /// Chosen answers not sent yet per group; All shows no arrow.
  final Map<AdminQuestionGroup, int> drafts;
  final ValueChanged<AdminQuestionGroup?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    int count(Map<AdminQuestionGroup, int> m, AdminQuestionGroup? g) =>
        g == null ? m.values.fold(0, (a, b) => a + b) : m[g] ?? 0;

    Widget chip(
      AdminQuestionGroup? group,
      String key,
      String Function(int) label,
    ) {
      final questions = count(counts, group);
      final notSent = drafts[group] ?? 0;
      return adminGroupChip(
        context,
        key: 'admin-questions-filter-$key',
        label: label(questions),
        selected: selected == group,
        onTap: () => onSelected(group),
        draftLabel: notSent == 0
            ? null
            : l.adminQuestionsDraftA11y(group!.name, questions, notSent),
      );
    }

    return Padding(
      // With big letters the arrow needs room above the buttons.
      padding: EdgeInsets.fromLTRB(
        16,
        math.max(0, 10 - _spaceAbove(context)),
        16,
        0,
      ),
      child: Wrap(
        spacing: 8,
        children: [
          chip(AdminQuestionGroup.urgent, 'urgent', l.adminQuestionsUrgent),
          chip(AdminQuestionGroup.job, 'job', l.adminQuestionsJobWaiting),
          chip(AdminQuestionGroup.noRush, 'norush', l.adminQuestionsNoRush),
          chip(null, 'all', l.adminQuestionsAll),
        ],
      ),
    );
  }
}

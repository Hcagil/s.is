import 'package:flutter/material.dart';

import '../../../app/back_button.dart';
import '../../../app/panel_look.dart';
import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_dashboard.dart';
import '../domain/admin_plain_title.dart';
import 'admin_english.dart';
import 'admin_block.dart';
import 'admin_question_group_header.dart';

/// The stages of part 2 ("Other tasks") of the admin Tasks page, then the
/// to-do lists; one card per stage, a tap on a task opens the details.
class AdminTasksLeft extends StatelessWidget {
  const AdminTasksLeft({
    super.key,
    required this.board,
    required this.expanded,
    required this.onShowAll,
  });

  final AdminTaskBoard board;

  /// Stages the owner opened with "Show all".
  final Set<AdminTaskGroup> expanded;
  final ValueChanged<AdminTaskGroup> onShowAll;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final children = <Widget>[];
    var startIndex = 0;
    for (final group in const [
      AdminTaskGroup.working,
      AdminTaskGroup.testers,
      AdminTaskGroup.designer,
      AdminTaskGroup.release,
      AdminTaskGroup.notStarted,
      AdminTaskGroup.later,
    ]) {
      if (board.count(group) == 0) continue;
      children.add(
        AdminTaskStage(
          group: group,
          board: board,
          limit: expanded.contains(group) ? null : 5,
          onShowAll: () => onShowAll(group),
          startIndex: startIndex,
          raised: children.isEmpty,
        ),
      );
      startIndex += board.rows[group]?.length ?? 0;
    }
    final todo = board.todo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        if (todo.isNotEmpty)
          adminTaskCard(
            l.adminDashTodo,
            l.adminDashTodoLine,
            [
              for (final (i, line) in todo.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SisMarkdown(line),
                ),
              ],
            ],
            headerKey: const ValueKey('admin-tasks-todo'),
            raised: children.isEmpty,
          ),
      ],
    );
  }
}

/// One stage card: title with its number, small line, its tasks.
class AdminTaskStage extends StatelessWidget {
  const AdminTaskStage({
    super.key,
    required this.group,
    required this.board,
    this.limit,
    this.onShowAll,
    this.startIndex = 0,
    this.waitsFor = false,
    this.raised = false,
  });

  final AdminTaskGroup group;
  final AdminTaskBoard board;

  /// Rows shown before "Show all"; null = every row.
  final int? limit;
  final VoidCallback? onShowAll;

  /// The number in the key of the first row.
  final int startIndex;

  /// Each row also says what the owner must do (the "Your review" card).
  final bool waitsFor;

  /// The first card of the tab.
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final all = board.rows[group] ?? const <AdminTaskRow>[];
    final shown = all.take(limit ?? all.length).toList();
    final body = <Widget>[];
    for (final (i, row) in shown.indexed) {
      if (i > 0) {
        body.add(const Divider(height: 1, indent: 16, endIndent: 16));
      }
      body.add(_line(context, row, startIndex + i));
    }
    if (shown.length < all.length) {
      body.add(
        TextButton(
          key: ValueKey('admin-tasks-show-all-${group.name}'),
          onPressed: onShowAll,
          child: Text(l.adminTasksShowAll(all.length)),
        ),
      );
    }
    final missing = board.count(group) - all.length;
    if (missing > 0) {
      body.add(
        Padding(
          padding: EdgeInsets.fromLTRB(16, all.isEmpty ? 12 : 4, 16, 12),
          child: Text(
            l.adminDashTasksMore(missing),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return adminTaskCard(
      '${_groupTitle(l, group)} · ${board.count(group)}',
      _groupLine(l, group),
      body,
      headerKey: ValueKey('admin-tasks-group-${group.name}'),
      raised: raised,
    );
  }

  Widget _line(BuildContext context, AdminTaskRow row, int i) => InkWell(
    key: ValueKey('admin-task-line-$i'),
    onTap: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => adminEnglish(context, _TaskDetailsPage(row)),
      ),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    adminPlainTitle(row.name.isNotEmpty ? row.name : row.goal),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  if (waitsFor && row.waitsFor.isNotEmpty)
                    Text(
                      adminPlainTitle(row.waitsFor),
                      style: TextStyle(color: SisBrand.of(context).muted),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: SisBrand.of(context).muted),
          ],
        ),
      ),
    ),
  );
}

/// One group of tasks: title, small line, rows.
Widget adminTaskCard(
  String title,
  String line,
  List<Widget> body, {
  Key? headerKey,
  bool raised = false,
}) => PanelGroup(
  raised: raised,
  bold: true,
  child: Card(
    margin: const EdgeInsets.only(top: panelCardGap),
    clipBehavior: Clip.antiAlias,
    // Else a card with one task is read out as one big button.
    semanticContainer: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminQuestionGroupHeader(key: headerKey, title: title, line: line),
        const Divider(height: 1),
        ...body,
      ],
    ),
  ),
);

String _groupTitle(AppLocalizations l, AdminTaskGroup group) => switch (group) {
  AdminTaskGroup.waitsYou => l.adminDashTasksWaitYou,
  AdminTaskGroup.testers => l.adminDashTasksTesters,
  AdminTaskGroup.designer => l.adminDashTasksDesigner,
  AdminTaskGroup.working => l.adminDashTasksWorking,
  AdminTaskGroup.release => l.adminDashTasksReady,
  AdminTaskGroup.notStarted => l.adminDashTasksNotStarted,
  AdminTaskGroup.later => l.adminDashTasksLater,
};

String _groupLine(AppLocalizations l, AdminTaskGroup group) => switch (group) {
  AdminTaskGroup.waitsYou => l.adminDashTasksWaitYouLine,
  AdminTaskGroup.testers => l.adminDashTasksTestersLine,
  AdminTaskGroup.designer => l.adminDashTasksDesignerLine,
  AdminTaskGroup.working => l.adminDashTasksWorkingLine,
  AdminTaskGroup.release => l.adminDashTasksReadyLine,
  AdminTaskGroup.notStarted => l.adminDashTasksNotStartedLine,
  AdminTaskGroup.later => l.adminDashTasksLaterLine,
};

/// The details of one task.
class _TaskDetailsPage extends StatelessWidget {
  const _TaskDetailsPage(this.row);

  final AdminTaskRow row;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final group = adminTaskGroup(row);
    final what = row.about.isNotEmpty ? row.about : row.goal;
    final you = group == AdminTaskGroup.waitsYou;
    Widget part(String id, String heading, String body) => Padding(
      key: ValueKey('admin-task-part-$id'),
      padding: const EdgeInsets.only(top: 16),
      child: AdminBlock(heading: heading, child: SisMarkdown(body)),
    );
    return Scaffold(
      backgroundColor: SisBrand.of(context).background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 16, 0),
              child: Row(
                children: [
                  SisBackButton(
                    key: const ValueKey('admin-task-details-back'),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: Text(l.adminDashTaskDetails, style: text.titleLarge),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _GroupLabel(group),
                    ),
                    if (row.name.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          adminPlainTitle(row.name),
                          style: text.titleLarge,
                        ),
                      ),
                    if (you && row.waitsFor.isNotEmpty)
                      part('todo', l.adminDashTaskToDo, row.waitsFor),
                    if (what.isNotEmpty)
                      part('what', l.adminDashTaskWhat, what),
                    if (!you && row.waitsFor.isNotEmpty)
                      part('waits', l.adminDashTaskWaitsFor, row.waitsFor),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The small quiet label with the task's group; not a button.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.group);

  final AdminTaskGroup group;

  @override
  Widget build(BuildContext context) {
    final brand = SisBrand.of(context);
    return Container(
      key: const ValueKey('admin-task-details-group'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: brand.surfaceHigh,
        borderRadius: BorderRadius.circular(SisSizes.radiusTag),
      ),
      child: Text(
        _groupTitle(AppLocalizations.of(context), group),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: brand.text),
      ),
    );
  }
}

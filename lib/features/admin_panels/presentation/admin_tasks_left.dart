import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_dashboard.dart';
import 'admin_english.dart';
import 'admin_question_group_header.dart';

/// The "All tasks" list of the admin Tasks page: one short line per task,
/// one card per group; a tap opens the details.
class AdminTasksLeft extends StatelessWidget {
  const AdminTasksLeft({super.key, required this.sessions, this.reviewKey});

  final List<AdminSession> sessions;

  /// Put on the card of the group "Your review", to scroll to it.
  final Key? reviewKey;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final muted = TextStyle(color: SisBrand.of(context).muted);
    final rows = [for (final s in sessions) ...s.rows];
    final hidden = adminHiddenTasks(sessions);

    final children = <Widget>[];
    var index = 0;
    for (final group in AdminTaskGroup.values) {
      final inGroup = rows.where((r) => adminTaskGroup(r) == group).toList();
      final extra = group == AdminTaskGroup.notStarted ? hidden : 0;
      if (inGroup.isEmpty && extra == 0) continue;
      final title = _groupTitle(l, group);
      final body = <Widget>[];
      for (final row in inGroup) {
        if (body.isNotEmpty) {
          body.add(const Divider(height: 1, indent: 16, endIndent: 16));
        }
        body.add(_line(context, row, index++));
      }
      if (extra > 0) {
        body.add(
          Padding(
            padding: EdgeInsets.fromLTRB(16, inGroup.isEmpty ? 12 : 4, 16, 12),
            child: Text(
              l.adminDashTasksMore(extra),
              style: muted.copyWith(fontSize: 15),
            ),
          ),
        );
      }
      children.add(
        KeyedSubtree(
          key: group == AdminTaskGroup.waitsYou ? reviewKey : null,
          child: adminTaskCard(
            '$title · ${inGroup.length + extra}',
            _groupLine(l, group),
            body,
            headerKey: ValueKey('admin-tasks-group-${group.name}'),
          ),
        ),
      );
    }
    final todo = [for (final s in sessions) ...s.todo];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        if (todo.isNotEmpty)
          adminTaskCard(l.adminDashTodo, l.adminDashTodoLine, [
            for (final (i, line) in todo.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: _ReadingText(line),
              ),
            ],
          ], headerKey: const ValueKey('admin-tasks-todo')),
      ],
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
              child: Text(
                row.name.isNotEmpty ? row.name : row.goal,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, height: 1.5),
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: SisBrand.of(context).muted,
            ),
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
}) => Card(
  margin: const EdgeInsets.only(top: 12),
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
    Widget part(String id, String heading, String body) => Card(
      key: ValueKey('admin-task-part-$id'),
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: text.bodyLarge?.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            _ReadingText(body),
          ],
        ),
      ),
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
                  IconButton(
                    key: const ValueKey('admin-task-details-back'),
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: Text(
                      l.adminDashTaskDetails,
                      style: text.titleMedium,
                    ),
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
                          row.name,
                          style: text.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: brand.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        _groupTitle(AppLocalizations.of(context), group),
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: brand.text),
      ),
    );
  }
}

/// Text to read: 17 with room between the lines.
class _ReadingText extends StatelessWidget {
  const _ReadingText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(
      fontSize: 17,
      height: 1.5,
      color: SisBrand.of(context).text,
    );
    // SisMarkdown takes its text size from the theme and its list numbers
    // from the default text style.
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(bodyMedium: style),
      ),
      child: DefaultTextStyle.merge(style: style, child: SisMarkdown(text)),
    );
  }
}

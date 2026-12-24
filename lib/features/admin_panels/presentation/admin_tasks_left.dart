import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_dashboard.dart';
import 'admin_english.dart';

/// The "Tasks left" list on the admin Dashboard: one short line per task,
/// one card per group; a tap opens the details.
class AdminTasksLeft extends StatelessWidget {
  const AdminTasksLeft({super.key, required this.sessions});

  final List<AdminSession> sessions;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final muted = TextStyle(color: SisBrand.of(context).muted);
    final rows = [for (final s in sessions) ...s.rows];
    // Not started tasks the computer counted but did not send.
    var hidden = 0;
    for (final s in sessions) {
      final sent = s.rows.where((r) => r.state == 'pending').length;
      hidden += math.max(0, (s.counts['pending'] ?? 0) - sent);
    }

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
      children.add(
        Card(
          margin: const EdgeInsets.only(top: 12),
          clipBehavior: Clip.antiAlias,
          // Else a card with one task is read out as one big button.
          semanticContainer: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$title · ${inGroup.length + extra}',
                      key: ValueKey('admin-tasks-group-${group.name}'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      _groupLine(l, group),
                      key: ValueKey('admin-tasks-group-line-${group.name}'),
                      style: muted.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ...body,
              if (extra > 0)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    inGroup.isEmpty ? 12 : 4,
                    16,
                    12,
                  ),
                  child: Text(
                    l.adminDashTasksMore(extra),
                    style: muted.copyWith(fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        for (final s in sessions)
          for (final line in s.todo)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SisMarkdown(line, color: muted.color),
            ),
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
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final brand = SisBrand.of(context);
    final group = adminTaskGroup(row);
    final what = row.about.isNotEmpty ? row.about : row.goal;
    final you = group == AdminTaskGroup.waitsYou;
    final bodyStyle = text.bodyLarge?.copyWith(
      fontSize: 17,
      height: 1.5,
      color: brand.text,
    );
    Widget part(String id, String heading, String body) => Card(
      key: ValueKey('admin-task-part-$id'),
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading, style: text.labelLarge?.copyWith(color: brand.muted)),
            const SizedBox(height: 8),
            // SisMarkdown takes its text size from the theme and its list numbers
            // from the default text style.
            Theme(
              data: theme.copyWith(
                textTheme: text.copyWith(bodyMedium: bodyStyle),
              ),
              child: DefaultTextStyle.merge(
                style: bodyStyle,
                child: SisMarkdown(body),
              ),
            ),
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

/// The small coloured label with the task's group.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.group);

  final AdminTaskGroup group;

  @override
  Widget build(BuildContext context) {
    final brand = SisBrand.of(context);
    final on = group == AdminTaskGroup.waitsYou;
    return Container(
      key: const ValueKey('admin-task-details-group'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: on ? SisBrand.forWhiteText(brand.brand) : brand.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        _groupTitle(AppLocalizations.of(context), group),
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: on ? Colors.white : brand.text),
      ),
    );
  }
}

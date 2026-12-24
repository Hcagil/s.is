import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_dashboard.dart';
import 'admin_english.dart';

/// The "Tasks left" list on the admin Dashboard: one short line per task in
/// four groups; a tap opens the details.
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
      final title = switch (group) {
        AdminTaskGroup.working => l.adminDashTasksWorking,
        AdminTaskGroup.waitsYou => l.adminDashTasksWaitYou,
        AdminTaskGroup.waitsOthers => l.adminDashTasksWaitOthers,
        AdminTaskGroup.notStarted => l.adminDashTasksNotStarted,
      };
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            '$title · ${inGroup.length + extra}',
            key: ValueKey('admin-tasks-group-${group.name}'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      );
      for (final row in inGroup) {
        children.add(_line(context, row, index++));
      }
      if (extra > 0) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(l.adminDashTasksMore(extra), style: muted),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        for (final s in sessions)
          for (final line in s.todo)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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

/// The details of one task.
class _TaskDetailsPage extends StatelessWidget {
  const _TaskDetailsPage(this.row);

  final AdminTaskRow row;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    Widget block(String heading, String body) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(heading, style: text.titleSmall),
        const SizedBox(height: 4),
        SisMarkdown(body),
      ],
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
                    child: Text(l.adminDashTaskDetails, style: text.titleLarge),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (row.name.isNotEmpty)
                      Text(
                        row.name,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    block(
                      l.adminDashTaskWhat,
                      row.about.isNotEmpty ? row.about : row.goal,
                    ),
                    if (row.waitsFor.isNotEmpty)
                      block(l.adminDashTaskWaitsFor, row.waitsFor),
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

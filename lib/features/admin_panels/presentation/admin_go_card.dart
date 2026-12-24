import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_models.dart';
import 'admin_answer_status.dart';
import 'admin_tasks_left.dart';

/// One card of tasks that wait for the owner's Go or Discard; a tap on a row
/// opens the whole text and the two buttons under it.
class AdminGoCard extends ConsumerWidget {
  const AdminGoCard({
    super.key,
    required this.title,
    required this.tasks,
    required this.open,
    required this.busy,
    required this.onToggle,
    required this.onDecide,
    this.headerKey,
  });

  final String title;
  final List<AdminTask> tasks;

  /// The id of the opened task, or null.
  final String? open;
  final bool busy;
  final ValueChanged<String> onToggle;
  final void Function(String id, bool go) onDecide;
  final Key? headerKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final body = <Widget>[];

    for (final t in tasks) {
      if (body.isNotEmpty) {
        body.add(const Divider(height: 1, indent: 16, endIndent: 16));
      }
      body.add(_task(context, ref, t));
    }

    return adminTaskCard(
      '$title · ${tasks.length}',
      l.adminTasksGoLine,
      body,
      headerKey: headerKey,
    );
  }

  Widget _task(BuildContext context, WidgetRef ref, AdminTask t) {
    final l = AppLocalizations.of(context);
    final isOpen = open == t.id;
    final muted = SisBrand.of(context).muted;

    return Column(
      key: ValueKey('admin-task-${t.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: isOpen,
          child: InkWell(
            onTap: () => onToggle(t.id),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.name,
                          style: const TextStyle(fontSize: 17, height: 1.5),
                        ),
                        if (t.change.isNotEmpty)
                          isOpen
                              ? _whole(context, t.change)
                              // Markdown marks are left out: the two lines are plain text.
                              : Text(
                                  t.change.replaceAll(RegExp(r'[*`]'), ''),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    height: 1.4,
                                    color: muted,
                                  ),
                                ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    isOpen ? Icons.expand_less : Icons.expand_more,
                    size: 24,
                    color: muted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (ref.watch(adminPanelsProvider).latestAnswer('task', id: t.id)
            case final a?)
          AdminAnswerStatusLine(
            key: ValueKey('admin-answer-${t.id}'),
            answer: a,
          ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (t.basis.isNotEmpty)
                  Text(
                    '${l.adminBasis}: ${t.basis.join(', ')}',
                    style: TextStyle(color: muted),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: ValueKey('admin-task-go-${t.id}'),
                        onPressed: busy ? null : () => onDecide(t.id, true),
                        child: Text(l.adminGo),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        key: ValueKey('admin-task-discard-${t.id}'),
                        onPressed: busy ? null : () => onDecide(t.id, false),
                        child: Text(l.adminDiscard),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _whole(BuildContext context, String text) {
    final theme = Theme.of(context);
    final muted = SisBrand.of(context).muted;
    // SisMarkdown takes its size from the theme.
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 17,
      height: 1.5,
      color: muted,
    );
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(bodyMedium: style),
      ),
      child: DefaultTextStyle.merge(
        style: style,
        child: SisMarkdown(text, color: muted),
      ),
    );
  }
}

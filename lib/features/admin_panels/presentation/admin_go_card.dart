import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import '../domain/admin_id_links.dart';
import 'admin_answer_status.dart';
import 'admin_number.dart';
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
    this.raised = false,
  });

  final String title;
  final List<AdminTask> tasks;

  /// The id of the opened task, or null.
  final String? open;
  final bool busy;
  final ValueChanged<String> onToggle;
  final void Function(String id, bool go) onDecide;
  final Key? headerKey;

  /// The first card of the page.
  final bool raised;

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
      raised: raised,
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
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            adminPlainTitle(t.name),
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                          if (t.change.isNotEmpty)
                            isOpen
                                ? SisMarkdown(t.change, color: muted)
                                // Markdown marks are left out: the two lines are plain text.
                                : Text(
                                    adminPlainTitle(t.change),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: muted),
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
        ),
        if (ref.watch(adminPanelsProvider).latestAnswer('task', id: t.id)
            case final a?)
          AdminAnswerStatusLine(
            key: ValueKey('admin-answer-${t.id}'),
            answer: a,
          ),
        if (isOpen)
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              t.id.startsWith('T-') ? 0 : 12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (t.basis.isNotEmpty)
                  Text(
                    '${l.adminBasis}: ${t.basis.map(adminWholeId).join(', ')}',
                    style: Theme.of(context).textTheme.bodySmall,
                    semanticsLabel: '${l.adminBasis}: ${t.basis.join(', ')}',
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    // One word per button: it shrinks only when it does not fit.
                    Expanded(
                      child: FilledButton(
                        key: ValueKey('admin-task-go-${t.id}'),
                        onPressed: busy ? null : () => onDecide(t.id, true),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(l.adminGo, maxLines: 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        key: ValueKey('admin-task-discard-${t.id}'),
                        onPressed: busy ? null : () => onDecide(t.id, false),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(l.adminDiscard, maxLines: 1),
                        ),
                      ),
                    ),
                  ],
                ),
                // The task's own number, small at the end.
                if (t.id.startsWith('T-')) ...[
                  // The gap keeps a tap meant for Go or Discard off the number.
                  const SizedBox(height: 8),
                  AdminNumber(t.id, below: 32),
                  const SizedBox(height: 32),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

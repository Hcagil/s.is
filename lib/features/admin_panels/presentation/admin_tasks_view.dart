import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/settings_row.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_dashboard.dart';
import '../domain/admin_models.dart';
import 'admin_answer_status.dart';
import 'admin_kept_pages.dart';
import 'admin_question_filters.dart';
import 'admin_tasks_left.dart';

class AdminTasksView extends ConsumerStatefulWidget {
  /// What stays open while another panel is shown; null = nothing is kept.
  final AdminKeptPages? kept;

  const AdminTasksView({super.key, this.kept});

  @override
  ConsumerState<AdminTasksView> createState() => _AdminTasksViewState();
}

class _AdminTasksViewState extends ConsumerState<AdminTasksView> {
  late final AdminKeptPages _kept = widget.kept ?? AdminKeptPages();
  String? get _open => _kept.task;
  set _open(String? id) => _kept.task = id;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);

    if (!s.hasSnapshot) {
      return const Align(
        alignment: Alignment.topCenter,
        child: SisProgressLine(),
      );
    }

    final tasks = s.snapshot.tasks
        .where((t) => !s.decidedTasks.contains(t.id))
        .toList();

    if (!_kept.taskPartChosen) {
      _kept.taskPartChosen = true;
      _kept.allTasks = tasks.isEmpty;
    }

    final d = s.snapshot.dashboard;
    final sessions = d?.sessions ?? const <AdminSession>[];

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 5,
              children: [
                adminGroupChip(
                  key: 'admin-tasks-part-go',
                  label: l.adminTasksYourGo(tasks.length),
                  selected: !_kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = false),
                ),
                adminGroupChip(
                  key: 'admin-tasks-part-all',
                  label: l.adminTasksAll(adminTaskTotal(sessions)),
                  selected: _kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = true),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: _kept.allTasks ? _allTasks(d, l) : _yourGo(tasks, l)),
      ],
    );
  }

  Widget _yourGo(List<AdminTask> tasks, AppLocalizations l) {
    if (tasks.isEmpty) {
      return _sentence(l.adminTasksEmpty);
    }

    const groups = ['M', 'C', 'S'];

    return ListView(
      key: const PageStorageKey('admin-tasks-list'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [for (final group in groups) ..._buildGroup(tasks, group, l)],
    );
  }

  Widget _allTasks(AdminDashboard? d, AppLocalizations l) {
    final nowSec =
        ref.read(adminClockProvider)().millisecondsSinceEpoch ~/ 1000;
    if (d != null && d.isStale(nowSec)) {
      return _sentence(
        l.adminDashboardStale,
        key: const ValueKey('admin-tasks-stale'),
      );
    }

    if (d == null ||
        (adminTaskTotal(d.sessions) == 0 &&
            d.sessions.every((x) => x.todo.isEmpty))) {
      return _sentence(l.adminTasksAllEmpty);
    }

    return ListView(
      key: const PageStorageKey('admin-tasks-all-list'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [AdminTasksLeft(sessions: d.sessions)],
    );
  }

  Widget _sentence(String text, {Key? key}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, key: key, textAlign: TextAlign.center),
    ),
  );

  List<Widget> _buildGroup(
    List<AdminTask> tasks,
    String group,
    AppLocalizations l,
  ) {
    final title = group == 'M'
        ? l.adminBoxM
        : group == 'C'
        ? l.adminBoxC
        : l.adminBoxS;

    final groupTasks = tasks.where((t) => t.group == group).toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    if (groupTasks.isEmpty) {
      return [];
    }

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 4),
        child: Text(
          '$title (${groupTasks.length})',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      for (final t in groupTasks)
        Column(
          key: ValueKey('admin-task-${t.id}'),
          children: [
            SisSettingsRow(
              icon: Icons.checklist_rounded,
              title: t.name,
              subtitle: t.change,
              fullSubtitle: true,
              markdownSubtitle: true,
              onTap: () => setState(() => _open = _open == t.id ? null : t.id),
            ),
            if (ref.watch(adminPanelsProvider).latestAnswer('task', id: t.id)
                case final a?)
              AdminAnswerStatusLine(
                key: ValueKey('admin-answer-${t.id}'),
                answer: a,
              ),
            if (_open == t.id)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (t.basis.isNotEmpty)
                      Text(
                        '${l.adminBasis}: ${t.basis.join(', ')}',
                        style: TextStyle(color: SisBrand.of(context).muted),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            key: ValueKey('admin-task-go-${t.id}'),
                            onPressed: _busy ? null : () => _decide(t.id, true),
                            child: Text(l.adminGo),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton(
                            key: ValueKey('admin-task-discard-${t.id}'),
                            onPressed: _busy
                                ? null
                                : () => _decide(t.id, false),
                            child: Text(l.adminDiscard),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
    ];
  }

  Future<void> _decide(String id, bool go) async {
    setState(() => _busy = true);
    final f = await ref
        .read(adminPanelsProvider.notifier)
        .decideTask(id, go: go);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (f == null) _open = null;
    });
    final l = AppLocalizations.of(context);
    showSisNotice(
      context,
      f == null ? l.adminDecided : l.adminSendFailed,
      isError: f != null,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/floating_bar.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_dashboard.dart';
import '../domain/admin_models.dart';
import 'admin_go_card.dart';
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
  bool _entered = false;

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

    final tasks =
        s.snapshot.tasks
            // A Go that waits on the phone is not done: its card stays with "Sending".
            .where(
              (t) =>
                  !s.decidedTasks.contains(t.id) ||
                  (s.latestAnswer('task', id: t.id)?.held ?? false),
            )
            .toList()
          ..sort((a, b) {
            final g = 'MCS'.indexOf(a.group).compareTo('MCS'.indexOf(b.group));
            return g != 0 ? g : a.id.compareTo(b.id);
          });
    final board = s.snapshot.taskBoard;
    final waiting = s.tasksWaiting;
    final others = board.total - board.count(AdminTaskGroup.waitsYou);

    // A task the owner has not seen yet wins over the part he left open.
    if (!_entered) {
      _entered = true;
      final seen = s.seen;
      final unseen =
          seen != null &&
          tasks.any((t) => !(seen['tasks'] ?? const <String>{}).contains(t.id));
      if (unseen || !_kept.taskPartChosen) _kept.allTasks = waiting == 0;
      _kept.taskPartChosen = true;
    }

    final d = s.snapshot.dashboard;
    final nowSec =
        ref.read(adminClockProvider)().millisecondsSinceEpoch ~/ 1000;
    final stale = d != null && d.isStale(nowSec);

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                adminGroupChip(
                  context,
                  key: 'admin-tasks-part-go',
                  label: l.adminTasksWaitYou(waiting),
                  selected: !_kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = false),
                ),
                adminGroupChip(
                  context,
                  key: 'admin-tasks-part-all',
                  label: l.adminTasksOther(others),
                  selected: _kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = true),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _kept.allTasks
              ? _other(board, others, stale, l)
              : _waiting(tasks, board, stale, l),
        ),
      ],
    );
  }

  /// The computer is silent: said on top, the lists stay.
  Widget _old(AppLocalizations l) => _sentence(
    l.adminDashboardStale,
    key: const ValueKey('admin-tasks-stale'),
  );

  Widget _waiting(
    List<AdminTask> tasks,
    AdminTaskBoard board,
    bool stale,
    AppLocalizations l,
  ) {
    final review = board.count(AdminTaskGroup.waitsYou);
    if (tasks.isEmpty && review == 0) {
      if (stale) return _old(l);
      // Never "nothing waits" when the computer does not say who waits.
      if (!board.waitsKnown) return const SizedBox.shrink();
      return _sentence(l.adminTasksEmpty);
    }

    return SingleChildScrollView(
      key: const PageStorageKey('admin-tasks-list'),
      padding: sisUnderBar(context, const EdgeInsets.fromLTRB(16, 0, 16, 16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stale) _old(l),
          for (final (letter, name) in [
            ('M', l.adminBoxM),
            ('C', l.adminBoxC),
            ('S', l.adminBoxS),
          ])
            if (tasks.any((t) => t.group == letter))
              _goCard(
                l.adminTasksFrom(name),
                tasks.where((t) => t.group == letter).toList(),
                ValueKey('admin-tasks-from-$letter'),
                raised: letter == tasks.first.group,
              ),
          if (review > 0)
            AdminTaskStage(
              group: AdminTaskGroup.waitsYou,
              board: board,
              waitsFor: true,
            ),
        ],
      ),
    );
  }

  Widget _other(
    AdminTaskBoard board,
    int others,
    bool stale,
    AppLocalizations l,
  ) {
    if (others == 0 && board.todo.isEmpty) {
      return stale ? _old(l) : _sentence(l.adminTasksAllEmpty);
    }

    return SingleChildScrollView(
      key: const PageStorageKey('admin-tasks-all-list'),
      padding: sisUnderBar(context, const EdgeInsets.fromLTRB(16, 0, 16, 16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stale) _old(l),
          AdminTasksLeft(
            board: board,
            expanded: _kept.taskShowAll,
            onShowAll: (g) => setState(() => _kept.taskShowAll.add(g)),
          ),
        ],
      ),
    );
  }

  Widget _goCard(
    String title,
    List<AdminTask> tasks,
    Key headerKey, {
    bool raised = false,
  }) => AdminGoCard(
    title: title,
    tasks: tasks,
    headerKey: headerKey,
    raised: raised,
    open: _open,
    busy: _busy,
    onToggle: (id) => setState(() => _open = _open == id ? null : id),
    onDecide: _decide,
  );

  Widget _sentence(String text, {Key? key}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, key: key, textAlign: TextAlign.center),
    ),
  );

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

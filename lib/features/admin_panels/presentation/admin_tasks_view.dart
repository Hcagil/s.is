import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_dashboard.dart';
import '../domain/admin_models.dart';
import 'admin_go_card.dart';
import 'admin_kept_pages.dart';
import 'admin_question_filters.dart';
import 'admin_tasks_left.dart';
import 'admin_unsent_row.dart';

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
  final _reviewKey = GlobalKey();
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

    // A task the owner has not seen yet wins over the part he left open.
    if (!_entered) {
      _entered = true;
      final seen = s.seen;
      final unseen =
          seen != null &&
          tasks.any((t) => !(seen['tasks'] ?? const <String>{}).contains(t.id));
      if (unseen || !_kept.taskPartChosen) _kept.allTasks = tasks.isEmpty;
      _kept.taskPartChosen = true;
    }

    final d = s.snapshot.dashboard;
    final sessions = d?.sessions ?? const <AdminSession>[];
    final nowSec =
        ref.read(adminClockProvider)().millisecondsSinceEpoch ~/ 1000;
    final stale = d != null && d.isStale(nowSec);
    final reviews = stale
        ? 0
        : sessions
              .expand((x) => x.rows)
              .where((r) => adminTaskGroup(r) == AdminTaskGroup.waitsYou)
              .length;

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                adminGroupChip(
                  context,
                  key: 'admin-tasks-part-go',
                  label: l.adminTasksYourGo(tasks.length),
                  selected: !_kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = false),
                ),
                adminGroupChip(
                  context,
                  key: 'admin-tasks-part-all',
                  label: l.adminTasksAll(
                    tasks.length + adminTaskTotal(sessions),
                  ),
                  selected: _kept.allTasks,
                  onTap: () => setState(() => _kept.allTasks = true),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _kept.allTasks
              ? _allTasks(tasks, d, stale, l)
              : _yourGo(tasks, reviews, l),
        ),
      ],
    );
  }

  Widget _yourGo(List<AdminTask> tasks, int reviews, AppLocalizations l) {
    final more = AdminUnsentRow(
      key: const ValueKey('admin-tasks-review-more'),
      text: l.adminTasksReviewMore(reviews),
      onTap: _openReview,
    );

    if (tasks.isEmpty) {
      final none = _sentence(l.adminTasksEmpty);
      if (reviews == 0) return none;
      return Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [none, more]),
        ),
      );
    }

    return SingleChildScrollView(
      key: const PageStorageKey('admin-tasks-list'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (letter, name) in [
            ('M', l.adminBoxM),
            ('C', l.adminBoxC),
            ('S', l.adminBoxS),
          ])
            if (tasks.any((t) => t.group == letter))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _goCard(
                  l.adminTasksFrom(name),
                  tasks.where((t) => t.group == letter).toList(),
                  ValueKey('admin-tasks-from-$letter'),
                ),
              ),
          if (reviews > 0) ...[const SizedBox(height: 8), more],
        ],
      ),
    );
  }

  Widget _goCard(String title, List<AdminTask> tasks, Key headerKey) =>
      AdminGoCard(
        title: title,
        tasks: tasks,
        headerKey: headerKey,
        open: _open,
        busy: _busy,
        onToggle: (id) => setState(() => _open = _open == id ? null : id),
        onDecide: _decide,
      );

  Widget _allTasks(
    List<AdminTask> tasks,
    AdminDashboard? d,
    bool stale,
    AppLocalizations l,
  ) {
    final old = _sentence(
      l.adminDashboardStale,
      key: const ValueKey('admin-tasks-stale'),
    );
    final empty =
        d == null ||
        (adminTaskTotal(d.sessions) == 0 &&
            d.sessions.every((x) => x.todo.isEmpty));

    if (tasks.isEmpty && stale) return old;
    if (tasks.isEmpty && empty) return _sentence(l.adminTasksAllEmpty);

    return SingleChildScrollView(
      key: const PageStorageKey('admin-tasks-all-list'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tasks.isNotEmpty)
            _goCard(
              l.adminTasksGoTitle,
              tasks,
              const ValueKey('admin-tasks-group-go'),
            ),
          if (stale)
            old
          else if (d != null)
            AdminTasksLeft(sessions: d.sessions, reviewKey: _reviewKey),
        ],
      ),
    );
  }

  Widget _sentence(String text, {Key? key}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, key: key, textAlign: TextAlign.center),
    ),
  );

  /// Shows All tasks with the group "Your review" at the top.
  void _openReview() {
    setState(() => _kept.allTasks = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _reviewKey.currentContext;
      if (c != null) unawaited(Scrollable.ensureVisible(c));
    });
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

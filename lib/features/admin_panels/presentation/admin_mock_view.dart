import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../app/new_theme.dart';
import '../../../app/floating_bar.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/presentation/conversation_tile.dart' show FadeDivider;
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_mock_approval.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_groups.dart';
import '../domain/admin_plain_title.dart';
import '../domain/admin_id_links.dart';
import 'admin_answer_status.dart';
import 'admin_dot_after.dart';
import 'admin_english.dart';
import 'admin_file_flow.dart';
import 'admin_kept_pages.dart';
import 'admin_preview_page.dart';
import 'admin_question_filters.dart';
import 'admin_talk_time.dart';
import 'admin_tasks_left.dart' show adminTaskCard;

/// The Mocks tab: mocks in one card per topic, filtered by state.
class AdminMockView extends ConsumerStatefulWidget {
  const AdminMockView({super.key, this.kept});

  /// What stays while another panel is shown; null = nothing is kept.
  final AdminKeptPages? kept;

  @override
  ConsumerState<AdminMockView> createState() => _AdminMockViewState();
}

class _AdminMockViewState extends ConsumerState<AdminMockView>
    with SingleTickerProviderStateMixin {
  late final AdminKeptPages _kept = widget.kept ?? AdminKeptPages();
  AdminMockState? get _filter => _kept.mockFilter;
  set _filter(AdminMockState? value) => _kept.mockFilter = value;
  Set<String> _open = {}; // ids drawn in the current list in the last build
  Set<String> _leaving = {};
  Set<String> _entering = {};
  Map<String, AdminMockState> _side = {}; // id -> state, as of the last build

  // One clock for all leaving rows: rows off screen are not built.
  late final AnimationController _move;
  late final Animation<double> _out;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    // The first 30% is a hold: the rows are still there.
    _out = CurvedAnimation(
      parent: _move,
      curve: const Interval(0.3, 1, curve: Curves.easeInCubic),
    );
    _move.addStatusListener((s) {
      if (s != AnimationStatus.completed) return;
      setState(() {
        _open.removeAll(_leaving);
        _entering = {};
      });
      _move.value = 0;
    });
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    final seen = ref.watch(adminPanelsProvider.select((s) => s.seen));
    final listed =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockApproved),
        ) ??
        const <int, int>{};
    final shipping =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockShipping),
        ) ??
        const <int, int>{};
    final changing =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockChanging),
        ) ??
        const <int, int>{};
    final topics =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockTopics),
        ) ??
        const <int, String>{};
    // A mock whose file is not on the phone yet stands here too.
    final all =
        ref
            .watch(adminFilesProvider)
            .where(
              (e) =>
                  e.isMock &&
                  (e.opensPreview ||
                      e.state == AdminFileState.receiving ||
                      e.state == AdminFileState.failed),
            )
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));
    // One row per mock: the newest version the phone knows of, here or not.
    final numbers = <int>{};
    final newestFirst = [...all]
      ..sort(
        (a, b) => adminSentAfter(a, b) ? -1 : (adminSentAfter(b, a) ? 1 : 0),
      );
    final mocks = [
      for (final e in newestFirst)
        if (numbers.add(e.mock!)) e,
    ]..sort((a, b) => b.at.compareTo(a.at));
    final direct = ref.watch(
      adminPanelsProvider.select((s) => s.conn == AdminConn.direct),
    );

    AdminMockState stateOf(AdminFileEntry m) => adminMockState(
      m,
      listed: listed,
      shipping: shipping,
      changing: changing,
    );
    // The opening button is picked once, when there is something to pick from.
    if (!_kept.mockFilterChosen && mocks.isNotEmpty) {
      _kept.mockFilterChosen = true;
      _kept.mockFilter = mocks.any((m) => stateOf(m) == AdminMockState.toCheck)
          ? AdminMockState.toCheck
          : null;
    }
    bool inFilter(AdminFileEntry m) => _filter == null || stateOf(m) == _filter;

    final still = MediaQuery.disableAnimationsOf(context);
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    // Changed rows: still drawn in the current list until they have moved away.
    final leaving = <String>{
      if (!still)
        for (final m in mocks)
          if (_open.contains(m.id) && !inFilter(m)) m.id,
    };
    // Changed rows that now belong to the current list move in.
    final entering = <String>{
      if (!still && _filter != null)
        for (final m in mocks)
          if (inFilter(m) &&
              (_entering.contains(m.id) ||
                  (_side.containsKey(m.id) && _side[m.id] != stateOf(m))))
            m.id,
    };
    final shown = [
      for (final m in mocks)
        if (inFilter(m) || leaving.contains(m.id)) m,
    ];
    // While another page covers this one, changed rows keep their old state.
    final held = <String>{
      if (!visible)
        for (final m in mocks)
          if (_side.containsKey(m.id) && _side[m.id] != stateOf(m)) m.id,
    };
    _open = <String>{for (final m in shown) m.id}
        .difference(held)
        .union(_open.intersection(held));
    _side = {
      for (final m in mocks)
        m.id: held.contains(m.id) ? _side[m.id]! : stateOf(m),
    };
    _leaving = leaving;
    _entering = entering;
    if (visible &&
        (leaving.isNotEmpty || entering.isNotEmpty) &&
        _move.isDismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _move.isDismissed) _move.forward();
      });
    }

    Widget row(AdminFileEntry m, {required bool last}) {
      final ships = adminMockIsShipping(m, shipping);
      final state = stateOf(m);
      final id = l.adminMockLabel(adminMockNumber(m.mock!));
      final date = adminQuestionTime(l, m.at ~/ 1000, DateTime.now()) ?? '';
      final sent = ref.watch(
        adminPanelsProvider.select(
          (s) =>
              s.latestLine(m.conv, adminMockApprovalText(m.mock!, m.version)),
        ),
      );
      final back = ref.watch(
        adminPanelsProvider.select(
          (s) =>
              s.latestLine(m.conv, adminMockTakeBackText(m.mock!, m.version)),
        ),
      );
      // The line of the step that did not happen.
      final refused = state == AdminMockState.approved ? back : sent;
      final stateName = switch (state) {
        AdminMockState.toCheck => l.adminMockStateToCheck,
        AdminMockState.changing => l.adminMockStateChanging,
        AdminMockState.approved => l.adminMockApproved,
      };
      // Null once the file is on the phone.
      final String? file = m.opensPreview
          ? null
          : m.gone
          ? l.adminMockFileGone
          : m.state == AdminFileState.receiving
          ? l.adminTalkFileDownloading
          : direct || (m.state == AdminFileState.failed && !m.waits)
          ? l.adminTalkFileDownloadFailed
          : l.adminMockFileWaits;
      // The row's title reads all of this out.
      // Day and time stay together; the dot stays with what is before it.
      final day = date.replaceAll(' ', '\u00a0');
      final note = ExcludeSemantics(
        child: Text(
          (_filter == null
                  ? l.adminMockRowState(stateName, day, adminWholeId(id))
                  : [
                      day,
                      adminWholeId(id),
                    ].where((s) => s.isNotEmpty).join(' · '))
              .replaceAll(' · ', '\u00a0· '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
      final name = Semantics(
        label: l.adminMockRowA11y(
          adminPlainTitle(m.mockName!),
          stateName,
          date,
          id,
        ),
        child: ExcludeSemantics(child: Text(adminPlainTitle(m.mockName!))),
      );
      final chevron = Icon(Icons.chevron_right, color: t.muted);
      return Column(
        children: [
          ListTile(
            key: ValueKey('admin-mock-${m.id}'),
            title:
                m.opensPreview &&
                    seen != null &&
                    !(seen['mock'] ?? const <String>{}).contains(
                      adminMockMark(m),
                    )
                ? AdminDotAfter(
                    name: name,
                    dot: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.circle,
                        key: ValueKey('admin-mock-dot-${m.id}'),
                        size: 10,
                        color: t.brand,
                        semanticLabel: l.adminMockNewA11y,
                      ),
                    ),
                  )
                : name,
            subtitle:
                (ships && state == AdminMockState.approved) || file != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      note,
                      if (ships && state == AdminMockState.approved)
                        Text(
                          l.adminMockShippingStarted,
                          key: ValueKey('admin-mock-shipping-${m.id}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      if (file != null)
                        Text(
                          file,
                          key: ValueKey('admin-mock-file-${m.id}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  )
                : note,
            trailing:
                m.opensPreview &&
                    state == AdminMockState.approved &&
                    !ships &&
                    m.conv != null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: ValueKey('admin-mock-menu-${m.id}'),
                        icon: Icon(
                          Icons.more_vert_rounded,
                          semanticLabel: l.adminMockMoreA11y,
                        ),
                        onPressed: () => askDeleteAdminMock(context, ref, m),
                      ),
                      chevron,
                    ],
                  )
                : m.opensPreview
                ? chevron
                : null,
            onTap: () {
              if (m.opensPreview) {
                ref
                    .read(adminPanelsProvider.notifier)
                    .markMockSeen(adminMockMark(m));
                showAdminPreview(context, m.id);
                return;
              }
              // A tap says why it is not here; a failed one is tried again.
              final why = m.gone
                  ? l.adminMockFileGone
                  : m.state == AdminFileState.receiving
                  ? l.adminTalkFileDownloading
                  : !direct && !(m.state == AdminFileState.failed && !m.waits)
                  ? l.adminTalkFileWaitsTap
                  : null;
              if (why == null) {
                unawaited(retryAdminFile(context, ref, m.id));
              } else {
                showSisNoticeOn(
                  Overlay.of(context, rootOverlay: true),
                  why,
                  // No tick: nothing was done. "Downloading" keeps its own.
                  isError: m.state != AdminFileState.receiving || m.gone,
                  keep: sisKeepLook(context),
                );
              }
            },
            onLongPress: () => askDeleteAdminMock(context, ref, m),
          ),
          if (refused != null && refused.status == AdminAnswerStatus.notSent)
            // At the start, however short the reason is.
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdminAnswerStatusLine(
                key: ValueKey('admin-mock-refused-${m.id}'),
                answer: refused,
                bare: true,
              ),
            ),
          if (!last) const FadeDivider(),
        ],
      );
    }

    Widget chip(String key, AdminMockState? f, String Function(int) label) {
      final n = f == null
          ? mocks.length
          // A row still moving away counts where it is drawn.
          : mocks
                .where(
                  (m) => f == (leaving.contains(m.id) ? _filter : stateOf(m)),
                )
                .length;
      final text = label(n);
      void tap() => setState(() {
        _filter = f;
        _open = {};
        _entering = {};
        _move.value = 0;
      });
      // Read out as "To check, 2 mocks": the chip's own text minus its number.
      return Semantics(
        label: l.adminMockGroupA11y(text.replaceFirst(RegExp(r' \d+$'), ''), n),
        button: true,
        selected: _filter == f,
        onTap: tap,
        excludeSemantics: true,
        child: adminGroupChip(
          context,
          key: key,
          label: text,
          selected: _filter == f,
          onTap: tap,
        ),
      );
    }

    final list = ListView(
      key: const ValueKey('admin-mock-list'),
      padding: sisUnderBar(context, const EdgeInsets.fromLTRB(16, 0, 16, 16)),
      children: [
        for (final (i, (topic, entries)) in adminMockCards(
          shown,
          topics,
        ).indexed)
          adminTaskCard(
            raised: i == 0,
            '${topic[0].toUpperCase()}${topic.substring(1)}',
            l.adminMockCount(entries.length),
            [
              for (final (i, m) in entries.indexed)
                if (entering.contains(m.id) || leaving.contains(m.id))
                  _leavingRow(
                    m.id,
                    row(m, last: i == entries.length - 1),
                    entering: entering.contains(m.id),
                  )
                else
                  row(m, last: i == entries.length - 1),
            ],
            headerKey: ValueKey('admin-mock-group-$topic'),
          ),
      ],
    );

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          // One line; too wide (large letters): swipe sideways.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                chip(
                  'admin-mock-filter-open',
                  AdminMockState.toCheck,
                  l.adminMockToCheckCount,
                ),
                chip(
                  'admin-mock-filter-changing',
                  AdminMockState.changing,
                  l.adminMockChangingCount,
                ),
                chip(
                  'admin-mock-filter-approved',
                  AdminMockState.approved,
                  l.adminMockApprovedCount,
                ),
                chip('admin-mock-filter-all', null, l.adminQuestionsAll),
              ],
            ),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(switch (_filter) {
                    AdminMockState.toCheck => l.adminMockToCheckEmpty,
                    AdminMockState.changing => l.adminMockChangingEmpty,
                    AdminMockState.approved => l.adminMockApprovedEmpty,
                    null => l.adminMockEmpty,
                  }),
                )
              : KeyedSubtree(
                  key: const PageStorageKey('admin-mock-scroll'),
                  child: list,
                ),
        ),
      ],
    );
  }

  /// A row moving out of this list, or back into it when `entering`: it
  /// shrinks towards its bottom (so it moves up) while sliding off to the side
  /// of the list it leaves. Entering plays the same movement backwards.
  Widget _leavingRow(String id, Widget child, {required bool entering}) {
    final Animation<double> p = entering ? ReverseAnimation(_out) : _out;
    final left = ReverseAnimation(p);
    final end = _filter == AdminMockState.approved
        ? const Offset(-0.35, 0)
        : const Offset(0.35, 0);
    return IgnorePointer(
      key: ValueKey(
        entering ? 'admin-mock-entering-$id' : 'admin-mock-leaving-$id',
      ),
      child: SizeTransition(
        sizeFactor: left,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(
          opacity: left,
          child: SlideTransition(
            position: Tween(begin: Offset.zero, end: end).animate(p),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The long-press delete sheet of a mock (public so tests can open it).
Future<void> askDeleteAdminMock(
  BuildContext context,
  WidgetRef ref,
  AdminFileEntry m,
) async {
  final dashboard = ref.read(adminPanelsProvider).snapshot.dashboard;
  final canTakeBack =
      m.conv != null &&
      adminMockIsApproved(
        m,
        dashboard?.mockApproved ?? const <int, int>{},
        dashboard?.mockShipping ?? const <int, int>{},
      ) &&
      !adminMockIsShipping(m, dashboard?.mockShipping ?? const <int, int>{});
  final undo = ref.read(adminMockUndoProvider.notifier);
  final files = ref.read(adminFilesProvider.notifier);
  final ok = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => adminEnglish(
      context,
      SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canTakeBack)
              ListTile(
                key: const ValueKey('admin-mock-take-back'),
                leading: const Icon(Icons.undo_rounded),
                title: Text(AppLocalizations.of(context).adminMockTakeBack),
                onTap: () => Navigator.of(ctx).pop('back'),
              ),
            ListTile(
              key: const ValueKey('admin-mock-delete'),
              leading: const Icon(Icons.delete_outline_rounded),
              title: Text(AppLocalizations.of(context).adminDelete),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    ),
  );
  if (ok == 'back') await undo.takeBack(m.id);
  if (ok == 'delete') await files.deleteMock(m.id);
}

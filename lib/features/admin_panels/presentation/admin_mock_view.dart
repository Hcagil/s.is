import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/presentation/conversation_tile.dart' show FadeDivider;
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_plain_title.dart';
import '../domain/admin_file_entry.dart';
import 'admin_english.dart';
import 'admin_kept_pages.dart';
import 'admin_preview_page.dart';
import 'admin_question_filters.dart';
import 'admin_talk_time.dart';

/// The Mock tab: stored live mocks, newest first, split into to check and approved.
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
  bool get _showApproved => _kept.approvedMocks;
  set _showApproved(bool value) => _kept.approvedMocks = value;
  Set<String> _open = {}; // ids drawn in the current list in the last build
  Set<String> _leaving = {};
  Set<String> _entering = {};
  Map<String, bool> _side = {}; // id -> approved, as of the last build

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
    final mocks =
        ref
            .watch(adminFilesProvider)
            .where(
              (e) => e.mock != null && e.mockName != null && e.opensPreview,
            )
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));

    final still = MediaQuery.disableAnimationsOf(context);
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    bool isApproved(AdminFileEntry m) =>
        adminMockIsApproved(m, listed, shipping);
    // Changed rows: still drawn in the current list until they have moved away.
    final leaving = <String>{
      if (!still)
        for (final m in mocks)
          if (_open.contains(m.id) && isApproved(m) != _showApproved) m.id,
    };
    // Changed rows that now belong to the current list move in.
    final entering = <String>{
      if (!still)
        for (final m in mocks)
          if (isApproved(m) == _showApproved &&
              (_entering.contains(m.id) ||
                  (_side.containsKey(m.id) && _side[m.id] != isApproved(m))))
            m.id,
    };
    final toCheck = [
      for (final m in mocks)
        if (!isApproved(m) || leaving.contains(m.id)) m,
    ];
    final approved = [
      for (final m in mocks)
        if (isApproved(m) || leaving.contains(m.id)) m,
    ];
    final shown = _showApproved ? approved : toCheck;
    // While another page covers this one, changed rows keep their old state.
    final held = <String>{
      if (!visible)
        for (final m in mocks)
          if (_side.containsKey(m.id) && _side[m.id] != isApproved(m)) m.id,
    };
    _open = <String>{for (final m in shown) m.id}
        .difference(held)
        .union(_open.intersection(held));
    _side = {
      for (final m in mocks)
        m.id: held.contains(m.id) ? _side[m.id]! : isApproved(m),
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

    Widget row(AdminFileEntry m) {
      final ships = adminMockIsShipping(m, shipping);
      final note = Text(
        [
          l.adminMockLabel(adminMockNumber(m.mock!)),
          ?adminQuestionTime(l, m.at ~/ 1000, DateTime.now()),
        ].join(' · '),
        style: Theme.of(context).textTheme.bodySmall,
      );
      final chevron = Icon(Icons.chevron_right, color: t.muted);
      return Column(
        children: [
          ListTile(
            key: ValueKey('admin-mock-${m.id}'),
            leading:
                seen != null &&
                    !(seen['mock'] ?? const <String>{}).contains(
                      adminMockMark(m),
                    )
                ? Icon(
                    Icons.circle,
                    key: ValueKey('admin-mock-dot-${m.id}'),
                    size: 10,
                    color: t.brand,
                  )
                : const SizedBox(width: 10),
            title: Text(adminPlainTitle(m.mockName!)),
            subtitle: ships && _showApproved
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      note,
                      Text(
                        l.adminMockShippingStarted,
                        key: ValueKey('admin-mock-shipping-${m.id}'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  )
                : note,
            trailing: _showApproved && !ships && m.conv != null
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
                : chevron,
            onTap: () {
              ref
                  .read(adminPanelsProvider.notifier)
                  .markMockSeen(adminMockMark(m));
              showAdminPreview(context, m.id);
            },
            onLongPress: () => askDeleteAdminMock(context, ref, m),
          ),
          const FadeDivider(),
        ],
      );
    }

    final list = ListView(
      key: const ValueKey('admin-mock-list'),
      children: [
        for (final m in shown)
          if (entering.contains(m.id))
            _leavingRow(m.id, row(m), entering: true)
          else if (leaving.contains(m.id))
            _leavingRow(m.id, row(m), entering: false)
          else
            row(m),
      ],
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            // Large letters on a narrow phone: the second chip goes below.
            child: Wrap(
              spacing: 8,
              children: [
                adminGroupChip(
                  context,
                  key: 'admin-mock-filter-open',
                  label: l.adminMockToCheckCount(toCheck.length),
                  selected: !_showApproved,
                  onTap: () => setState(() {
                    _showApproved = false;
                    _open = {};
                    _entering = {};
                    _move.value = 0;
                  }),
                ),
                adminGroupChip(
                  context,
                  key: 'admin-mock-filter-approved',
                  label: l.adminMockApproved,
                  selected: _showApproved,
                  onTap: () => setState(() {
                    _showApproved = true;
                    _open = {};
                    _entering = {};
                    _move.value = 0;
                  }),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    _showApproved
                        ? l.adminMockApprovedEmpty
                        : l.adminMockToCheckEmpty,
                  ),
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
    final end = _showApproved ? const Offset(-0.35, 0) : const Offset(0.35, 0);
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

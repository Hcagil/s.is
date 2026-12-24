import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_file_entry.dart';
import 'admin_english.dart';
import 'admin_preview_page.dart';

/// The Mock tab: stored live mocks, newest first, split into to check and approved.
class AdminMockView extends ConsumerStatefulWidget {
  const AdminMockView({super.key});

  @override
  ConsumerState<AdminMockView> createState() => _AdminMockViewState();
}

class _AdminMockViewState extends ConsumerState<AdminMockView>
    with SingleTickerProviderStateMixin {
  bool _showApproved = false;
  Set<String> _open = {}; // ids drawn under "To check" in the last build
  Set<String> _leaving = {};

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
      setState(() => _open.removeAll(_leaving));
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
    // Just approved: still drawn under "To check" until it has moved away.
    final leaving = <String>{
      if (!still && !_showApproved)
        for (final m in mocks)
          if (adminMockIsApproved(m, listed) && _open.contains(m.id)) m.id,
    };
    final toCheck = [
      for (final m in mocks)
        if (!adminMockIsApproved(m, listed) || leaving.contains(m.id)) m,
    ];
    final approved = [
      for (final m in mocks)
        if (adminMockIsApproved(m, listed)) m,
    ];
    final shown = _showApproved ? approved : toCheck;
    _open = _showApproved ? {} : {for (final m in toCheck) m.id};
    _leaving = leaving;
    if (visible && leaving.isNotEmpty && _move.isDismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _move.isDismissed) _move.forward();
      });
    }

    // Beside the name there is no room for the date with big letters.
    final bigLetters = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    Widget date(AdminFileEntry m) => Text(
      DateFormat.yMMMd(l.localeName)
          .format(DateTime.fromMillisecondsSinceEpoch(m.at)),
      style: Theme.of(context).textTheme.bodySmall,
    );

    Widget row(AdminFileEntry m) => ListTile(
      key: ValueKey('admin-mock-${m.id}'),
      leading:
          seen != null &&
              !(seen['mock'] ?? const <String>{}).contains(adminMockMark(m))
          ? Icon(
              Icons.circle,
              key: ValueKey('admin-mock-dot-${m.id}'),
              size: 10,
              color: t.brand,
            )
          : const SizedBox(width: 10),
      title: Text(l.adminMockLabel(adminMockNumber(m.mock!))),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            m.mockName!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: SisBrand.of(context).muted),
          ),
          if (bigLetters) date(m),
        ],
      ),
      trailing: bigLetters ? null : date(m),
      onTap: () {
        ref.read(adminPanelsProvider.notifier).markMockSeen(adminMockMark(m));
        showAdminPreview(context, m.id);
      },
      onLongPress: () => askDeleteAdminMock(context, ref, m),
    );

    final list = ListView(
      key: const ValueKey('admin-mock-list'),
      children: [
        for (final m in shown)
          leaving.contains(m.id) ? _leavingRow(m.id, row(m)) : row(m),
      ],
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            // Large letters on a narrow phone: the second chip goes below.
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('admin-mock-filter-open'),
                  label: Text(l.adminMockToCheckCount(toCheck.length)),
                  selected: !_showApproved,
                  onSelected: (_) => setState(() => _showApproved = false),
                ),
                ChoiceChip(
                  key: const ValueKey('admin-mock-filter-approved'),
                  label: Text(l.adminMockApproved),
                  selected: _showApproved,
                  onSelected: (_) => setState(() => _showApproved = true),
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
              : list,
        ),
      ],
    );
  }

  /// A row on its way to "Approved": it shrinks towards its bottom (so it
  /// moves up) while sliding right, towards the chip.
  Widget _leavingRow(String id, Widget child) {
    final left = ReverseAnimation(_out);
    return IgnorePointer(
      key: ValueKey('admin-mock-leaving-$id'),
      child: SizeTransition(
        sizeFactor: left,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(
          opacity: left,
          child: SlideTransition(
            position: Tween(
              begin: Offset.zero,
              end: const Offset(0.35, 0),
            ).animate(_out),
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
  final ok = await showModalBottomSheet<bool>(
    context: context,
    builder: (ctx) => adminEnglish(
      context,
      SafeArea(
        child: ListTile(
          key: const ValueKey('admin-mock-delete'),
          leading: const Icon(Icons.delete_outline_rounded),
          title: Text(AppLocalizations.of(context).adminDelete),
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ),
    ),
  );
  if (ok == true) {
    await ref.read(adminFilesProvider.notifier).deleteMock(m.id);
  }
}

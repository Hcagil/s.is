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

class _AdminMockViewState extends ConsumerState<AdminMockView> {
  bool _showApproved = false;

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

    final toCheck = [
      for (final m in mocks)
        if (!adminMockIsApproved(m, listed)) m,
    ];
    final approved = [
      for (final m in mocks)
        if (adminMockIsApproved(m, listed)) m,
    ];
    final shown = _showApproved ? approved : toCheck;

    final list = ListView(
      key: const ValueKey('admin-mock-list'),
      children: [
        for (final m in shown)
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
            title: Text(l.adminMockLabel(adminMockNumber(m.mock!))),
            subtitle: Text(
              m.mockName!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              DateFormat.yMMMd(l.localeName)
                  .format(DateTime.fromMillisecondsSinceEpoch(m.at)),
              style: TextStyle(color: SisBrand.of(context).muted),
            ),
            onTap: () {
              ref
                  .read(adminPanelsProvider.notifier)
                  .markMockSeen(adminMockMark(m));
              showAdminPreview(context, m.id);
            },
            onLongPress: () => askDeleteAdminMock(context, ref, m),
          ),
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

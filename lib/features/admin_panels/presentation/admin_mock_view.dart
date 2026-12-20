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

/// The Mock tab: every stored live mock, newest first.
class AdminMockView extends ConsumerWidget {
  const AdminMockView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    final seen = ref.watch(adminPanelsProvider.select((s) => s.seen));
    final mocks =
        ref
            .watch(adminFilesProvider)
            .where(
              (e) => e.mock != null && e.mockName != null && e.opensPreview,
            )
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));

    if (mocks.isEmpty) return Center(child: Text(l.adminMockEmpty));

    return ListView(
      key: const ValueKey('admin-mock-list'),
      children: [
        for (final m in mocks)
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

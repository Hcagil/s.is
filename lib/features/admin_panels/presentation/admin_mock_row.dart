import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_request.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_marks.dart';

/// A mock sent in Talk: one pressable line "Mock 12: feature name" instead
/// of a file bubble. Pressing it opens the Mock tab with that mock open.
class AdminMockRow extends ConsumerWidget {
  const AdminMockRow({super.key, required this.entry});
  final AdminFileEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    final text =
        '${l.adminMockLabel(adminMockNumber(entry.mock!))}: ${entry.mockName!}';
    final replaced = entry.state == AdminFileState.replaced;

    void onTap() {
      if (!replaced) {
        ref.read(adminMockRequestProvider.notifier).request(entry.id);
        return;
      }
      AdminFileEntry? newest;
      for (final e in ref.read(adminFilesProvider)) {
        if (e.opensPreview && e.mock == entry.mock) {
          if (newest == null || e.at > newest.at) newest = e;
        }
      }
      if (newest != null) {
        ref.read(adminMockRequestProvider.notifier).request(newest.id);
      }
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: ValueKey('admin-mock-row-${entry.id}'),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: 0.78 * MediaQuery.sizeOf(context).width,
        ),
        decoration: BoxDecoration(
          color: t.theirs,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: replaced ? l.adminFileReplacedA11y(entry.mockName!) : text,
              excludeSemantics: true,
              onTap: onTap,
              child: InkWell(
                onTap: onTap,
                // A hold must not count as a tap on a replaced card.
                onLongPress: replaced ? () {} : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text,
                      style: TextStyle(
                        color: t.onTheirs,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (replaced)
                      Text(
                        l.adminFileReplaced,
                        style: TextStyle(
                          color: t.onTheirs.withValues(alpha: 0.7),
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            // The replaced card's own label already opens the newest version: one node.
            ExcludeSemantics(
              excluding: replaced,
              child: Semantics(
                label: l.adminMockOpenA11y(
                  l.adminMockLabel(adminMockNumber(entry.mock!)),
                ),
                excludeSemantics: true,
                child: FilledButton(
                  key: ValueKey('admin-mock-open-${entry.id}'),
                  onPressed: onTap,
                  child: Text(l.adminMockOpen),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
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

    void onTap() =>
        ref.read(adminMockRequestProvider.notifier).request(entry.id);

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
              label: text,
              excludeSemantics: true,
              onTap: onTap,
              child: InkWell(
                onTap: onTap,
                child: Text(
                  text,
                  style: TextStyle(
                    color: t.onTheirs,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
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
          ],
        ),
      ),
    );
  }
}

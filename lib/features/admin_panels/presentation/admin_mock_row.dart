import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_request.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_plain_title.dart';
import 'admin_number.dart';

/// Opens the mock of a card; a replaced card opens the newest version.
void openAdminMockCard(WidgetRef ref, AdminFileEntry entry) {
  if (entry.state != AdminFileState.replaced) {
    ref.read(adminMockRequestProvider.notifier).request(entry.id);
    return;
  }
  final newest = adminNewestPreview(ref.read(adminFilesProvider), entry.mock!);
  if (newest != null) {
    ref.read(adminMockRequestProvider.notifier).request(newest.id);
  }
}

/// A mock sent in Talk: one pressable line "Mock 12: feature name" instead
/// of a file bubble. Pressing it opens that mock over the chat.
/// The word "Approved" on a mock card. It appears only once no page covers the
/// chat, so that the change is seen; a card already approved just shows it.
class _ApprovedMark extends StatefulWidget {
  const _ApprovedMark({required this.entryId, required this.approved});

  final String entryId;
  final bool approved;

  @override
  State<_ApprovedMark> createState() => _ApprovedMarkState();
}

class _ApprovedMarkState extends State<_ApprovedMark> {
  late bool _shown = widget.approved;

  @override
  Widget build(BuildContext context) {
    if (!widget.approved) {
      _shown = false;
    } else if (!_shown && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _shown = true;
    }
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 400),
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: a, child: child),
      ),
      child: !_shown
          ? const SizedBox.shrink()
          : Semantics(
              label: l.adminMockApprovedA11y,
              excludeSemantics: true,
              child: Text(
                l.adminMockApproved,
                key: ValueKey('admin-mock-approved-${widget.entryId}'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: t.onTheirs.withValues(alpha: 0.7)),
              ),
            ),
    );
  }
}

class AdminMockRow extends ConsumerWidget {
  const AdminMockRow({super.key, required this.entry, this.messageText});
  final AdminFileEntry entry;

  /// The text of the message bubble this card is drawn in; null: a bubble of its own.
  final String? messageText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    final text =
        '${l.adminMockLabel(adminMockNumber(entry.mock!))}: ${entry.mockName!}';
    final replaced = entry.state == AdminFileState.replaced;
    // The message above already says the name.
    final titled = !(messageText?.contains(text) ?? false);

    void onTap() => openAdminMockCard(ref, entry);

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
    // The mark is about the version this card opens (a replaced card opens the newest).
    final approved = ref.watch(
      adminFilesProvider.select((s) {
        final e = replaced
            ? adminNewestPreview(s, entry.mock!)
            : s.where((e) => e.id == entry.id).firstOrNull;
        return e != null && adminMockIsApproved(e, listed, shipping);
      }),
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (titled) ...[
          Semantics(
            button: true,
            label: adminPlainTitle(
              replaced
                  ? l.adminFileReplacedA11y(entry.mockName!)
                  : entry.mockName!,
            ),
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
                    adminPlainTitle(entry.mockName!),
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: t.onTheirs),
                  ),
                  // Inside a message its bubble says it, beside the time.
                  if (replaced && messageText == null)
                    Text(
                      l.adminFileReplaced,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: t.onTheirs.withValues(alpha: 0.7)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // A replaced card's own title already opens the newest version: one node.
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ExcludeSemantics(
              excluding: replaced && titled,
              child: Semantics(
                label: replaced
                    ? l.adminFileReplacedA11y(adminPlainTitle(entry.mockName!))
                    : l.adminMockOpenA11y(
                        l.adminMockLabel(adminMockNumber(entry.mock!)),
                      ),
                excludeSemantics: true,
                // Clipped to its shape: no glow inside a card.
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(SisSizes.radiusButton),
                  child: FilledButton(
                    key: ValueKey('admin-mock-open-${entry.id}'),
                    onPressed: onTap,
                    child: Text(l.adminMockOpen),
                  ),
                ),
              ),
            ),
            _ApprovedMark(entryId: entry.id, approved: approved),
          ],
        ),
        // Clear of the button's glow.
        const SizedBox(height: 12),
        AdminNumber(l.adminMockLabel(adminMockNumber(entry.mock!))),
      ],
    );
    final key = ValueKey('admin-mock-row-${entry.id}');
    // The whole card opens the mock; its own buttons win over this.
    Widget tapAll(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onTap,
      onLongPress: replaced ? () {} : null,
      child: child,
    );
    if (messageText != null) {
      return KeyedSubtree(key: key, child: tapAll(content));
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: tapAll(
        Container(
          key: key,
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          constraints: BoxConstraints(
            maxWidth: 0.78 * MediaQuery.sizeOf(context).width,
          ),
          decoration: BoxDecoration(
            color: t.theirs,
            borderRadius: BorderRadius.circular(SisSizes.radiusCard),
            border: Border.all(
              width: 1.5,
              color: t.theirsStroke ?? Colors.transparent,
            ),
          ),
          child: content,
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import 'admin_talk_composer.dart';
import 'admin_answer_status.dart';
import 'admin_file_row.dart';

class AdminConversationView extends ConsumerWidget {
  const AdminConversationView({
    super.key,
    required this.conv,
    required this.topic,
    required this.onBack,
  });

  final String conv;
  final String topic;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);

    final msgs = s.snapshot.messages.where((m) => m.conv == conv).toList();
    final files = ref
        .watch(adminFilesProvider)
        .where((f) => f.conv == conv)
        .toList();
    final c = s.snapshot.conversations.where((c) => c.id == conv).firstOrNull;

    final loading = s.histPending.contains(conv);
    // One hint: the computer said it could not send the whole conversation, else fewer messages than the conversation has (an old computer sends no count: the global flag).
    final older = c != null && c.full == false;
    final short = c != null && c.n > 0
        ? msgs.length < c.n
        : s.snapshot.truncated;

    // Messages carry seconds; a file row carries milliseconds.
    final rows = <(int, Widget)>[
      for (final m in msgs)
        (
          m.at,
          _Bubble(
            key: ValueKey('admin-msg-${m.id}'),
            text: m.text,
            mine: m.from == 'owner',
          ),
        ),
      for (final f in files) (f.at ~/ 1000, AdminFileRow(entry: f)),
    ]..sort((a, b) => b.$1.compareTo(a.$1));

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('admin-talk-back'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: onBack,
            ),
            Expanded(
              child: Text(
                topic,
                style: Theme.of(context).textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        if (c != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                TextButton.icon(
                  key: const ValueKey('admin-conv-done'),
                  icon: Icon(
                    s.isDone(c)
                        ? Icons.undo_rounded
                        : Icons.check_circle_outline_rounded,
                  ),
                  label: Text(
                    s.isDone(c) ? l.adminTalkReopen : l.adminTalkMarkDone,
                  ),
                  onPressed: () async {
                    final done = s.isDone(c);
                    final f = await ref
                        .read(adminPanelsProvider.notifier)
                        .setConversationDone(conv, !done);
                    if (f != null && context.mounted) {
                      showSisNotice(
                        context,
                        done ? l.adminTalkReopenFailed : l.adminTalkDoneFailed,
                        isError: true,
                      );
                    }
                  },
                ),
                TextButton.icon(
                  key: const ValueKey('admin-conv-pin'),
                  icon: Icon(
                    s.isPinned(c) ? Icons.push_pin : Icons.push_pin_outlined,
                  ),
                  label: Text(
                    s.isPinned(c) ? l.adminTalkUnpin : l.adminTalkPin,
                  ),
                  onPressed: () async {
                    final pinned = s.isPinned(c);
                    final f = await ref
                        .read(adminPanelsProvider.notifier)
                        .setConversationPinned(conv, !pinned);
                    if (f != null && context.mounted) {
                      showSisNotice(
                        context,
                        pinned ? l.adminTalkUnpinFailed : l.adminTalkPinFailed,
                        isError: true,
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        if (loading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              l.adminTalkHistoryLoading,
              key: const ValueKey('admin-talk-history-loading'),
              style: TextStyle(color: t.muted),
            ),
          )
        else if (older)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              l.adminTalkOlderMissing,
              key: const ValueKey('admin-talk-older-missing'),
              style: TextStyle(color: t.muted),
            ),
          )
        else if (short)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              l.adminTalkTruncated,
              key: const ValueKey('admin-talk-truncated'),
              style: TextStyle(color: t.muted),
            ),
          ),
        Expanded(
          child: ListView(
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [for (final r in rows) r.$2],
          ),
        ),
        if (s.latestAnswer('talk', id: conv) case final a?)
          AdminAnswerStatusLine(answer: a),
        AdminTalkComposer(key: ValueKey('admin-composer-$conv'), conv: conv),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.text, required this.mine});

  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    final bg = mine ? (t.mine ?? t.brand) : t.theirs;
    final fg = mine ? t.onMine : t.onTheirs;

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(text, style: TextStyle(color: fg)),
      ),
    );
  }
}

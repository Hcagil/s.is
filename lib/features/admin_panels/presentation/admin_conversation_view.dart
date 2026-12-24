import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import 'admin_talk_composer.dart';
import 'admin_answer_status.dart';
import 'admin_file_bubble.dart';
import 'admin_file_row.dart';
import '../application/admin_chat_overrides.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_models.dart';
import '../domain/admin_talk_feed.dart';
import '../../chat/presentation/day_chip.dart';
import 'admin_mock_row.dart';
import 'admin_anchor_flash.dart';
import 'admin_anchored_list.dart';
import 'admin_own_sends.dart';
import 'admin_id_link_open.dart';
import '../domain/admin_id_links.dart';
import '../../../core/date_label.dart';
import '../../chat/domain/message.dart';
import 'admin_talk_time.dart';

final _chatOverrides = adminChatOverrides();
const _listPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

class AdminConversationView extends ConsumerWidget {
  const AdminConversationView({
    super.key,
    required this.conv,
    required this.topic,
    required this.onBack,
    this.about,
    this.anchorId,
    this.place = 0,
    this.onPlace,
  });

  /// The mock the conversation was opened from, or null (the Talk tab).
  final AdminMockAbout? about;

  final String conv;
  final String topic;
  final VoidCallback onBack;

  /// A question id: the view opens at the first manager message that holds it, when that message is loaded.
  final String? anchorId;

  /// How far the list is scrolled up from its newest end when the view opens.
  final double place;

  /// Told each new place.
  final ValueChanged<double>? onPlace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);

    final msgs = s.snapshot.messages.where((m) => m.conv == conv).toList();
    final files = ref
        .watch(adminFilesProvider)
        .where((f) => f.conv == conv)
        .toList();
    final replaced = ref
        .watch(adminReplacedProvider)
        .where((f) => f.conv == conv)
        .toList();
    final c = s.snapshot.conversations.where((c) => c.id == conv).firstOrNull;
    final linkable = adminLinkableIds(
      questions: s.snapshot.questions,
      files: ref.watch(adminFilesProvider),
      decided: [for (final d in s.snapshot.decided) d.id],
    );

    final loading = s.histPending.contains(conv);
    // One hint: the computer said it could not send the whole conversation, else fewer messages than the conversation has (an old computer sends no count: the global flag).
    final older = c != null && c.full == false;
    final short = c != null && c.n > 0
        ? msgs.length < c.n
        : s.snapshot.truncated;

    final now = DateTime.now();
    // Oldest first: one row per message or file, day lines between days.
    final feed = buildTalkFeed(msgs, [...files, ...replaced]);
    final replacedIds = {for (final f in replaced) f.id};
    final rows = <Widget>[];
    int? anchorRow;
    DateTime? prev;
    for (final item in feed) {
      if (prev == null || !isSameLocalDay(prev, item.at)) {
        rows.add(
          DayChip(
            textStyle: Theme.of(context).textTheme.bodySmall,
            key: ValueKey(
              'admin-day-${item.at.toLocal().toIso8601String().substring(0, 10)}',
            ),
            at: item.at,
            now: now,
            label: adminDayLabel(l, item.at, now),
          ),
        );
      }
      prev = item.at;
      final f = item.file;
      final m = item.message;
      if (f != null) {
        final row = _fileRow(
          f,
          item.at,
          replacedIds.contains(f.id),
          item.captionFrom,
          linkable,
        );
        final isAnchor =
            anchorRow == null &&
            anchorId != null &&
            f.dir == AdminFileDir.down &&
            ((f.pointer?.meta ?? f.meta)?.caption?.contains(anchorId!) ??
                false);
        if (isAnchor) anchorRow = rows.length;
        rows.add(
          isAnchor
              ? AdminAnchorFlash(
                  key: ValueKey('admin-anchor-${f.id}'),
                  child: row,
                )
              : row,
        );
      } else if (m != null) {
        final bubble = _Bubble(
          key: ValueKey('admin-msg-${m.id}'),
          text: m.text,
          mine: m.from == 'owner',
          about: m.about,
          time: clockTime(item.at),
          linkable: linkable,
        );
        final isAnchor =
            anchorRow == null &&
            anchorId != null &&
            m.from != 'owner' &&
            m.text.contains(anchorId!);
        if (isAnchor) anchorRow = rows.length;
        rows.add(
          isAnchor
              ? AdminAnchorFlash(
                  key: ValueKey('admin-anchor-${m.id}'),
                  child: bubble,
                )
              : bubble,
        );
      }
    }

    // Keyboard up with very little height (phone on its side): what is not needed for writing gives way.
    return LayoutBuilder(
      builder: (context, box) {
        final room =
            View.of(context).viewInsets.bottom > 0 && box.maxHeight < 220
            ? box.maxHeight
            : null;
        final head = room == null || room >= 210;
        return Column(
          children: [
            if (head)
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
                      style: Theme.of(context).textTheme.titleLarge,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            if (head && loading)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Text(
                  l.adminTalkHistoryLoading,
                  key: const ValueKey('admin-talk-history-loading'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (head && older)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Text(
                  l.adminTalkOlderMissing,
                  key: const ValueKey('admin-talk-older-missing'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (head && short)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Text(
                  l.adminTalkTruncated,
                  key: const ValueKey('admin-talk-truncated'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            Expanded(
              // The scope lets the chat's file widgets read the admin file store.
              child: AdminOwnSends(
                rows: [
                  for (final item in feed)
                    (
                      id: item.file?.id ?? item.message!.id,
                      mine: item.file != null
                          ? item.file!.dir == AdminFileDir.up
                          // The Approve button's own line is not typed here: the
                          // chat stays where it is.
                          : item.message!.from == 'owner' &&
                                !item.message!.text.startsWith(
                                  'Approved: Mock-M-',
                                ),
                    ),
                ],
                builder: (sends) => ProviderScope(
                  overrides: _chatOverrides,
                  // Opened at a message: only the rows near it are built.
                  child: anchorRow == null
                      ? _TalkList(
                          // A new list starts at its end.
                          key: ValueKey(sends),
                          start: sends == 0 ? place : 0,
                          onPlace: onPlace,
                          children: rows.reversed.toList(),
                        )
                      : AdminAnchoredList(
                          sends: sends,
                          padding: _listPadding,
                          older: rows
                              .sublist(0, anchorRow + 1)
                              .reversed
                              .toList(),
                          newer: rows.sublist(anchorRow + 1),
                        ),
                ),
              ),
            ),
            if (room == null)
              if (s.latestAnswer('talk', id: conv) case final a?)
                AdminAnswerStatusLine(answer: a),
            AdminTalkComposer(
              key: ValueKey('admin-composer-$conv'),
              conv: conv,
              about: about,
              compact: room != null,
              showChip:
                  room == null ||
                  room >= 88 + MediaQuery.textScalerOf(context).scale(24),
            ),
          ],
        );
      },
    );
  }
}

/// The rows, newest at the bottom; keeps its owner told where it is scrolled to.
class _TalkList extends StatefulWidget {
  const _TalkList({
    super.key,
    required this.start,
    required this.onPlace,
    required this.children,
  });

  final double start;
  final ValueChanged<double>? onPlace;
  final List<Widget> children;

  @override
  State<_TalkList> createState() => _TalkListState();
}

class _TalkListState extends State<_TalkList> {
  late final _controller = ScrollController(
    initialScrollOffset: widget.start,
    keepScrollOffset: false,
  );

  @override
  void initState() {
    super.initState();
    widget.onPlace?.call(widget.start);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) {
        if (n.depth == 0) widget.onPlace?.call(n.metrics.pixels);
        return false;
      },
      child: ListView(
        controller: _controller,
        reverse: true,
        padding: _listPadding,
        children: widget.children,
      ),
    );
  }
}

/// The widget of one file row. Mock rows keep their own line; the chat card draws the states that carry a file; the rest keeps the row with its retry.
Widget _fileRow(
  AdminFileEntry f,
  DateTime at,
  bool replaced,
  AdminMessage? caption,
  Set<String> linkable,
) {
  if (replaced) return AdminMockRow(entry: f);
  if (f.isMock) {
    return f.opensPreview ? AdminMockRow(entry: f) : AdminFileRow(entry: f);
  }
  return switch (f.state) {
    // A computer photo that did not load keeps its card; a tap tries again.
    AdminFileState.failed when f.isReceivedPhoto => AdminFileBubble(
      entry: f,
      at: at,
      caption: caption,
      linkable: linkable,
    ),
    AdminFileState.sending ||
    AdminFileState.sent ||
    AdminFileState.receiving ||
    AdminFileState.ready => AdminFileBubble(
      entry: f,
      at: at,
      caption: caption,
      linkable: linkable,
    ),
    _ => AdminFileRow(entry: f),
  };
}

class _Bubble extends ConsumerWidget {
  const _Bubble({
    super.key,
    required this.text,
    required this.mine,
    required this.time,
    this.about,
    required this.linkable,
  });

  final AdminMockAbout? about;

  final String text;
  final bool mine;

  /// The clock time (HH:mm), shown small at the bottom right.
  final String time;

  /// Ids that may be tapped (open questions and mocks).
  final Set<String> linkable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (mine && about != null) AdminAboutLine(about!, color: fg),
            mine
                ? Text(linkifyAdminIds(text), style: TextStyle(color: fg))
                : SisMarkdown(
                    linkifyAdminIds(text, linkable),
                    color: fg,
                    onOtherLink: (id) => openAdminIdLink(context, ref, id),
                  ),
            Text(
              time,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: fg.withValues(alpha: SisTokens.timeOpacity),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

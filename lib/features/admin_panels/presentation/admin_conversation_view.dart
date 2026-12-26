import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/delivery_tick.dart';
import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../app/floating_bar.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/delivery.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import 'admin_talk_composer.dart';
import 'admin_answer_status.dart';
import 'admin_cut_name.dart';
import 'admin_file_bubble.dart';
import 'admin_file_row.dart';
import '../application/admin_chat_overrides.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_mock_approval.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import '../domain/admin_talk_feed.dart';
import '../../chat/presentation/day_chip.dart';
import 'admin_mock_row.dart';
import 'admin_anchor_flash.dart';
import 'admin_anchored_list.dart';
import 'admin_own_sends.dart';
import 'admin_undo_bar.dart';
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
    this.showNotice = true,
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

  /// False where a notice must not show (the chat beside an opened mock).
  final bool showNotice;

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
    String? opensAt;
    final rowOf = <String, int>{};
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
      if (f != null && m == null) {
        final row = KeyedSubtree(
          key: ValueKey('admin-file-at-${f.id}'),
          child: _fileRow(
            f,
            item.at,
            replacedIds.contains(f.id),
            item.captionFrom,
            linkable,
            captionAbove: item.captionAbove,
          ),
        );
        final isAnchor =
            opensAt == null &&
            anchorId != null &&
            f.dir == AdminFileDir.down &&
            ((f.pointer?.meta ?? f.meta)?.caption?.contains(anchorId!) ??
                false);
        if (isAnchor) opensAt = f.id;
        rowOf[f.id] = rows.length;
        rows.add(row);
      } else if (m != null) {
        final bubble = _Bubble(
          key: ValueKey('admin-msg-${m.aid ?? m.id}'),
          text: m.text,
          mine: m.from == 'owner',
          about: m.about,
          time: clockTime(item.at),
          linkable: linkable,
          card: f == null
              ? null
              : _fileRow(
                  f,
                  item.at,
                  replacedIds.contains(f.id),
                  null,
                  linkable,
                  messageText: m.text,
                ),
          replaced: f != null && replacedIds.contains(f.id),
          onWords: f != null && (f.opensPreview || replacedIds.contains(f.id))
              ? () => openAdminMockCard(ref, f)
              : null,
        );
        final isAnchor =
            opensAt == null &&
            anchorId != null &&
            m.from != 'owner' &&
            m.text.contains(anchorId!);
        if (isAnchor) opensAt = m.id;
        rowOf[m.id] = rows.length;
        rowOf[m.aid ?? m.id] = rows.length;
        if (f != null) rowOf[f.id] = rows.length;
        rows.add(bubble);
      }
    }

    // What is on its way stands here at once, until the computer's own row (its aid) takes its place.
    final waiting = <String>[];
    for (final a in s.unconfirmedTalk(conv)) {
      final id = '${a.message['answer_id']}';
      // A mock line on its way does not move the chat; a waiting one shows.
      if (a.status != AdminAnswerStatus.sending ||
          msgs.any((m) => m.aid == id) ||
          adminIsMockLine('${a.message['text']}') && !a.held) {
        continue;
      }
      waiting.add(id);
      if (prev == null || !isSameLocalDay(prev, a.sentAt)) {
        rows.add(
          DayChip(
            textStyle: Theme.of(context).textTheme.bodySmall,
            key: ValueKey(
              'admin-day-${a.sentAt.toLocal().toIso8601String().substring(0, 10)}',
            ),
            at: a.sentAt,
            now: now,
            label: adminDayLabel(l, a.sentAt, now),
          ),
        );
      }
      prev = a.sentAt;
      rowOf[id] = rows.length;
      rows.add(
        _Bubble(
          key: ValueKey('admin-msg-$id'),
          text: '${a.message['text']}',
          mine: true,
          about: AdminMockAbout.tryParse(a.message['about']),
          time: clockTime(a.sentAt.toLocal()),
          pending: true,
          linkable: linkable,
        ),
      );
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
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16),
                      // A long name with large letters scrolls here; the
                      // write box keeps its room.
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: math.max(48, box.maxHeight / 4),
                        ),
                        child: SingleChildScrollView(
                          key: const ValueKey('admin-talk-title'),
                          child: AdminCutName(
                            adminPlainTitle(topic),
                            // The title is "name · number"; about.name may be shortened.
                            name: about == null
                                ? ''
                                : adminPlainTitle(topic).split(' · ').first,
                            style: Theme.of(context).textTheme.titleLarge,
                            below: true,
                            numberStyle: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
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
              child: SisUnderDock(
                dock: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (room == null)
                      AdminUnconfirmedTalk(
                        answers: [
                          for (final a in s.unconfirmedTalk(conv))
                            if (a.status != AdminAnswerStatus.sending) a,
                        ],
                      ),
                    AdminTalkComposer(
                      key: ValueKey('admin-composer-$conv'),
                      conv: conv,
                      about: about,
                      compact: room != null,
                      showChip:
                          room == null ||
                          room >=
                              88 + MediaQuery.textScalerOf(context).scale(24),
                    ),
                  ],
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // The scope lets the chat's file widgets read the admin file store.
                    AdminOwnSends(
                      conv: conv,
                      rows: [
                        for (final item in feed) ...[
                          ?item.file?.id,
                          ?item.message?.aid ?? item.message?.id,
                        ],
                        ...waiting,
                      ],
                      opensAt: opensAt,
                      builder: (sends, anchored, atOpened) {
                        // Anchored at the asked message it opened at, else at the
                        // row that was newest when it opened (or he sent): later
                        // rows do not move what is being read.
                        final at = rowOf[anchored] ?? rows.length - 1;
                        final older = rows.sublist(0, at + 1);
                        if (atOpened) {
                          older[at] = AdminAnchorFlash(
                            key: ValueKey('admin-anchor-$anchored'),
                            child: older[at],
                          );
                        }
                        return ProviderScope(
                          overrides: _chatOverrides,
                          child: AdminAnchoredList(
                            // A new list starts at its anchor: the newest row,
                            // or the asked one.
                            key: ValueKey((sends, atOpened ? anchored : null)),
                            // Reopened at the kept place, unless a question or
                            // a send sets where it opens.
                            start: sends == 0 && !atOpened ? place : 0,
                            onPlace: onPlace,
                            sends: sends,
                            below: s.latestAnswer('talk', id: conv)?.status,
                            padding: _listPadding,
                            older: older.reversed.toList(),
                            newer: rows.sublist(at + 1),
                          ),
                        );
                      },
                    ),
                    // The notice lies over the messages: the chat keeps its
                    // height, so nothing being read moves.
                    if (showNotice)
                      Positioned.fill(
                        child: Builder(
                          builder: (context) => Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: EdgeInsets.only(
                                bottom: MediaQuery.paddingOf(context).bottom,
                              ),
                              child: const AdminUndoBar(safeBottom: false),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The widget of one file row. Mock rows keep their own line; the chat card draws the states that carry a file; the rest keeps the row with its retry.
Widget _fileRow(
  AdminFileEntry f,
  DateTime at,
  bool replaced,
  AdminMessage? caption,
  Set<String> linkable, {
  String? messageText,
  bool captionAbove = false,
}) {
  if (replaced) return AdminMockRow(entry: f, messageText: messageText);
  if (f.isMock) {
    return f.opensPreview
        ? AdminMockRow(entry: f, messageText: messageText)
        : AdminFileRow(entry: f);
  }
  return switch (f.state) {
    // A computer photo that did not load keeps its card; a tap tries again.
    AdminFileState.failed when f.isReceivedPhoto => AdminFileBubble(
      entry: f,
      at: at,
      caption: caption,
      linkable: linkable,
      captionAbove: captionAbove,
    ),
    AdminFileState.sending ||
    AdminFileState.sent ||
    AdminFileState.receiving ||
    AdminFileState.ready => AdminFileBubble(
      entry: f,
      at: at,
      caption: caption,
      linkable: linkable,
      captionAbove: captionAbove,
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
    this.card,
    this.onWords,
    this.replaced = false,
    this.pending = false,
    required this.linkable,
  });

  final AdminMockAbout? about;

  /// The mock card of this message, under its text.
  final Widget? card;

  /// A press on the text (a mock's message opens the mock); links in it keep
  /// their own.
  final VoidCallback? onWords;

  /// A newer version replaced this mock: said beside the time, so the row
  /// keeps its height.
  final bool replaced;

  final String text;
  final bool mine;

  /// The clock time (HH:mm), shown small at the bottom right.
  final String time;

  /// Ids that may be tapped (open questions and mocks).
  final Set<String> linkable;

  /// On its way: the clock stands after the time.
  final bool pending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SisBrand.of(context);
    final bg = mine ? (t.mine ?? t.brand) : t.theirs;
    final fg = mine ? t.onMine : t.onTheirs;
    final words = mine
        ? Text(linkifyAdminIds(text), style: TextStyle(color: fg))
        : SisMarkdown(
            linkifyAdminIds(text, linkable),
            color: fg,
            keepBreaks: true,
            onOtherLink: (id) => openAdminIdLink(context, ref, id),
          );
    final small = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: fg.withValues(alpha: SisTokens.timeOpacity));
    final clock = pending
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(time, style: small),
              const SizedBox(width: 4),
              DeliveryTick(delivery: Delivery.pending, color: small?.color),
            ],
          )
        : Text(time, style: small);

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
            if (card case final card?)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    // The card's button is the one for screen readers.
                    excludeFromSemantics: true,
                    onTap: onWords,
                    // A hold is not a press: nothing happens, as on every
                    // other message.
                    onLongPress: onWords == null ? null : () {},
                    child: words,
                  ),
                  const SizedBox(height: 8),
                  card,
                ],
              )
            else
              words,
            if (replaced)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      AppLocalizations.of(context).adminFileReplaced,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  ),
                  const SizedBox(width: 8),
                  clock,
                ],
              )
            else
              clock,
          ],
        ),
      ),
    );
  }
}

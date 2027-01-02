import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/floating_bar.dart';
import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/settings_row.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/presentation/conversation_tile.dart' show FadeDivider;
import '../../chat/presentation/message_menu_card.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import '../domain/admin_talk_feed.dart';
import 'admin_conversation_view.dart';
import 'admin_kept_pages.dart';
import 'admin_rename_dialog.dart';
import 'admin_talk_composer.dart';
import 'admin_talk_time.dart';
import 'admin_answer_status.dart';
import 'admin_undo_bar.dart';
import 'admin_work_colors.dart';

class AdminTalkView extends ConsumerStatefulWidget {
  /// What stays open while another panel is shown; null = nothing is kept.
  final AdminKeptPages? kept;

  /// A conversation opened or closed: the screen reads [kept] again.
  final VoidCallback? onConversation;

  const AdminTalkView({super.key, this.kept, this.onConversation});

  @override
  ConsumerState<AdminTalkView> createState() => _AdminTalkViewState();
}

class _AdminTalkViewState extends ConsumerState<AdminTalkView> {
  late final AdminKeptPages _kept = widget.kept ?? AdminKeptPages();
  String? get _open => _kept.conversation;
  set _open(String? id) {
    if (id == _kept.conversation) return;
    _kept.conversation = id;
    // A conversation opened from the list starts at its newest end.
    _kept.place = 0;
  }

  bool _showDone = false;
  late bool _told = _open != null;

  /// The screen is told in the same frame, so the list keeps its room.
  void _show(String? id) {
    setState(() => _open = id);
    _told = id != null;
    widget.onConversation?.call();
  }

  @override
  void initState() {
    super.initState();
    _told; // read before a gone conversation is dropped
    final s = ref.read(adminPanelsProvider);
    // It may be gone since it was kept.
    if (s.hasSnapshot && !s.snapshot.conversations.any((c) => c.id == _open)) {
      _open = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);

    if (!s.hasSnapshot) {
      return const SafeArea(
        child: Align(alignment: Alignment.topCenter, child: SisProgressLine()),
      );
    }

    final convs = s.snapshot.conversations;

    final want = s.talkOpenConv;
    if (want != null && convs.any((c) => c.id == want)) {
      _open = want;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(adminPanelsProvider.notifier).clearTalkOpen();
      });
    }

    if (_told != (_open != null)) {
      _told = _open != null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onConversation?.call();
      });
    }

    if (_open != null) {
      final c = convs.where((c) => c.id == _open).firstOrNull;
      if (c != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(
              ref
                  .read(adminPanelsProvider.notifier)
                  .markConversationRead(c, c.mat),
            );
          }
        });
      }
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _show(null);
        },
        child: AdminConversationView(
          key: ValueKey('admin-conv-$_open'),
          conv: _open!,
          topic: c?.topic ?? '',
          place: _kept.place,
          onPlace: (p) => _kept.place = p,
          onBack: () => _show(null),
        ),
      );
    }

    final last = lastTimeByConv(s.snapshot.messages);
    final list = convs.isEmpty
        ? Center(child: Text(l.adminTalkEmpty))
        : ListView(
            key: const PageStorageKey('admin-talk-list'),
            children: [
              for (final c in s.talkOrder) _tile(c, s, last),
              if (s.doneList.isNotEmpty) ...[
                SisSettingsRow(
                  key: const ValueKey('admin-done-header'),
                  icon: _showDone
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  title: l.adminTalkDoneSection(s.doneList.length),
                  showArrow: false,
                  onTap: () => setState(() => _showDone = !_showDone),
                ),
                const FadeDivider(),
                if (_showDone)
                  for (final c in s.doneList) _tile(c, s, last),
              ],
            ],
          );
    return SisUnderDock(
      fill: SisBrand.of(context).surface,
      dock: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // A take-back that ends after he left its chat is still told here.
          const AdminUndoBar(safeBottom: false),
          AdminUnconfirmedTalk(answers: s.unconfirmedTalk(null)),
          const AdminTalkComposer(),
        ],
      ),
      child: list,
    );
  }

  Widget _tile(
    AdminConversation c,
    AdminPanelsState s,
    Map<String, DateTime> last,
  ) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    final unread = c.isUnread(s.readUpto[c.id] ?? 0);
    return Column(
      key: ValueKey('admin-conv-tile-${c.id}'),
      children: [
        _unreadRow(
          unread,
          Builder(
            builder: (rowCtx) => SisSettingsRow(
              onLongPress: () => _openMenu(rowCtx, c, s),
              icon: unread
                  ? Icons.mark_chat_unread_outlined
                  : Icons.chat_bubble_outline_rounded,
              iconColor: unread ? t.brand : null,
              title: adminPlainTitle(c.topic),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  // The owner's yellow (the amber of the shell dot), badge as on the bar.
                  if (c.waiting > 0)
                    Badge(
                      backgroundColor: adminWorkDotColors['shell'],
                      textColor: adminOnWorkBadge,
                      label: Text('${c.waiting}'),
                    ),
                  if (last[c.id] != null || c.at > 0)
                    Text(
                      adminListTime(
                        l,
                        last[c.id] ??
                            DateTime.fromMillisecondsSinceEpoch(c.at * 1000),
                        DateTime.now(),
                      ),
                      key: ValueKey('admin-conv-time-${c.id}'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (s.isPinned(c) && !s.isDone(c))
                    Icon(
                      Icons.push_pin,
                      key: ValueKey('admin-conv-pinmark-${c.id}'),
                      size: 16,
                      color: t.muted,
                      semanticLabel: l.adminTalkPinned,
                    ),
                ],
              ),
              onTap: () {
                unawaited(
                  ref
                      .read(adminPanelsProvider.notifier)
                      .markConversationRead(c, c.mat),
                );
                unawaited(
                  ref.read(adminPanelsProvider.notifier).requestHistory(c.id),
                );
                _show(c.id);
              },
            ),
          ),
        ),
        const FadeDivider(),
      ],
    );
  }

  Future<void> _openMenu(
    BuildContext rowCtx,
    AdminConversation c,
    AdminPanelsState s,
  ) async {
    final l = AppLocalizations.of(context);
    final box = rowCtx.findRenderObject() as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final pinned = s.isPinned(c);
    final done = s.isDone(c);
    final value = await showMenuCard<String>(
      rowCtx,
      anchor: anchor,
      cardKey: const ValueKey('admin-conv-menu'),
      actions: [
        MenuCardAction<String>(
          value: 'pin',
          keyId: 'pin',
          rowKey: const ValueKey('admin-conv-pin'),
          icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
          label: pinned ? l.adminTalkUnpin : l.adminTalkPin,
        ),
        MenuCardAction<String>(
          value: 'done',
          keyId: 'done',
          rowKey: const ValueKey('admin-conv-done'),
          icon: done ? Icons.undo_rounded : Icons.check_circle_outline_rounded,
          label: done ? l.adminTalkReopen : l.adminTalkMarkDone,
        ),
        MenuCardAction<String>(
          value: 'rename',
          keyId: 'rename',
          rowKey: const ValueKey('admin-conv-rename'),
          icon: Icons.edit_outlined,
          label: l.adminRename,
        ),
      ],
    );
    if (value == null || !mounted) return;
    if (value == 'rename') {
      final title = await showAdminRenameDialog(context, initial: c.topic);
      if (title == null || !mounted) return;
      final r = await ref
          .read(adminPanelsProvider.notifier)
          .renameConversation(c.id, title);
      if (!mounted) return;
      final text = r.failure != null
          ? l.adminTalkRenameFailed
          : switch (r.refused) {
              null => null,
              AdminAnswerCode.convMissing => l.adminReasonConvMissing,
              _ => l.adminTalkRenameRejected,
            };
      if (text != null) showSisNotice(context, text, isError: true);
      return;
    }
    final notifier = ref.read(adminPanelsProvider.notifier);
    final f = value == 'pin'
        ? await notifier.setConversationPinned(c.id, !pinned)
        : await notifier.setConversationDone(c.id, !done);
    if (f != null && mounted) {
      showSisNotice(
        context,
        value == 'pin'
            ? (pinned ? l.adminTalkUnpinFailed : l.adminTalkPinFailed)
            : (done ? l.adminTalkReopenFailed : l.adminTalkDoneFailed),
        isError: true,
      );
    }
  }
}

/// An unread conversation is heavy and filled.
Widget _unreadRow(bool unread, Widget row) => Builder(
  builder: (context) {
    if (!unread) return row;
    final th = Theme.of(context);
    return Theme(
      data: th.copyWith(
        textTheme: th.textTheme.copyWith(
          bodyLarge: th.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: SisBrand.of(context).surfaceHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: row,
      ),
    );
  },
);

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../core/failure.dart';
import '../../../core/startup_marks.dart';
import '../../../core/upper_case.dart';
import '../application/archive_providers.dart';
import 'archive_reveal_list.dart';
import 'archived_chats_page.dart';
import 'chat_undo_bar.dart';
import '../domain/message.dart';
import '../application/chat_controllers.dart';
import '../application/chat_delete_controller.dart';
import '../application/chat_list_filter.dart';
import '../application/chat_selection_controller.dart';
import '../application/message_opener.dart';
import '../domain/conversation.dart';
import '../domain/highlight.dart';
import 'member_name.dart';
import 'message_screen.dart';
import 'new_chat_page.dart';
import 'new_group_page.dart';
import 'person_avatar.dart';
import '../../../l10n/app_localizations.dart';
import 'conversation_tile.dart';

/// The member's conversations, newest first, with a picker for starting one.
class ConversationList extends ConsumerStatefulWidget {
  const ConversationList({super.key});

  @override
  ConsumerState<ConversationList> createState() => _ConversationListState();
}

class _ConversationListState extends ConsumerState<ConversationList> {
  final _buttonsKey = GlobalKey();
  double _buttonsHeight = 0;

  void _measureButtons() {
    final box = _buttonsKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    if (box.size.height != _buttonsHeight) {
      setState(() => _buttonsHeight = box.size.height);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final conversations = ref.watch(conversationListProvider);
    final groupsOnly = ref.watch(chatListGroupsOnlyProvider);
    final hasArchived = ref.watch(
      archivedChatsProvider.select((a) => a.isNotEmpty),
    );
    final searchQuery = ref.watch(
      chatListSearchProvider.select((s) => s.query),
    );
    // A search failure keeps whatever results were already on screen; only
    // the notice is new.
    ref.listen(chatListSearchProvider.select((s) => s.failure), (
      previous,
      next,
    ) {
      if (next != null) showSisNotice(context, next.message, isError: true);
    });
    // A delete the server refused (the rows are already back): say why, once.
    ref.listen(chatDeleteProvider.select((s) => s.failure), (previous, next) {
      if (next == null) return;
      showSisNotice(context, next.message, isError: true);
      ref.read(chatDeleteProvider.notifier).consumeFailure();
    });
    final selecting = ref.watch(
      chatSelectionProvider.select((s) => s.isNotEmpty),
    );
    final undoShowing = ref.watch(
      chatDeleteProvider.select((s) => s.notice != null),
    );
    // Timing only (label, never data): first build that has rows.
    if (conversations.value?.isNotEmpty ?? false) {
      StartupMarks.mark('list-rows');
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureButtons();
    });
    // Room under the last row for the floating buttons (they sit 16 px above
    // the safe area; the Undo bar lifts them by 64).
    final reserve = selecting
        ? 0.0
        : _buttonsHeight +
              16 +
              MediaQuery.paddingOf(context).bottom +
              (undoShowing ? 64 : 0);

    return Scaffold(
      body: Column(
        children: [
          const _ListSearchField(),
          const _FilterChips(),
          Expanded(
            child: !isSearchable(searchQuery)
                ? switch (conversations) {
                    AsyncData(:final value) when value.isEmpty =>
                      const _Empty(),
                    // A refresh keeps the previous rows; a first load or account
                    // change holds none.
                    AsyncData(:final List<Conversation> value) ||
                    AsyncLoading(:final List<Conversation> value?)
                        when value.isNotEmpty && !conversations.hasError =>
                      _visibleList(
                        context,
                        ref,
                        value,
                        hasArchived,
                        groupsOnly,
                        reserve,
                      ),
                    AsyncError(:final error) => _Failed(
                      reason: failureReason(error),
                      onRetry: () =>
                          ref.read(conversationListProvider.notifier).refresh(),
                    ),
                    _ => const _LateLoadingLogo(),
                  }
                : const _SearchResults(),
          ),
        ],
      ),
      bottomSheet: const ChatUndoBar(),
      floatingActionButton: selecting
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: undoShowing ? 64 : 0),
              child: Wrap(
                key: _buttonsKey,
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  FloatingActionButton.extended(
                    key: const ValueKey('new-group'),
                    heroTag: 'new-group',
                    onPressed: () => _startGroup(context, ref),
                    icon: const Icon(Icons.groups_outlined),
                    label: Text(l.commonNewGroup),
                  ),
                  FloatingActionButton.extended(
                    key: const ValueKey('new-chat'),
                    heroTag: 'new-chat',
                    onPressed: () => _startChat(context, ref),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(l.pickerNewChat),
                  ),
                ],
              ),
            ),
    );
  }
}

/// The un-archived chats; the "Archived chats" row hides above them while
/// anything is archived (when every chat is archived, the row shows alone).
Widget _visibleList(
  BuildContext context,
  WidgetRef ref,
  List<Conversation> all,
  bool hasArchived,
  bool groupsOnly,
  double bottomPadding,
) {
  final l = AppLocalizations.of(context);
  final shown = [
    for (final c in all)
      if (!c.archived && (!groupsOnly || c.isGroup)) c,
  ];
  final pinned = [
    for (final c in shown)
      if (c.pinned) c,
  ];
  final rest = [
    for (final c in shown)
      if (!c.pinned) c,
  ];
  // A row is a Conversation, or a String section header (only while
  // something is pinned).
  final rows = <Object>[
    if (pinned.isNotEmpty) ...[
      l.listPinnedHeader,
      ...pinned,
      if (rest.isNotEmpty) l.listChatsHeader,
    ],
    ...rest,
  ];
  return ArchiveRevealList(
    header: hasArchived ? const ArchivedChatsRow() : null,
    itemCount: rows.length,
    separatorBuilder: (_, i) => rows[i] is String || rows[i + 1] is String
        ? const SizedBox.shrink()
        : const FadeDivider(),
    itemBuilder: (context, i) => switch (rows[i]) {
      final String text => _SectionHeader(
        text,
        key: ValueKey('list-header-$i'),
      ),
      final Conversation c => ConversationTile(c, key: ValueKey(c.id)),
      _ => const SizedBox.shrink(),
    },
    onRefresh: () => ref.read(conversationListProvider.notifier).refresh(),
    findItemIndexCallback: (key) {
      final i = rows.indexWhere(
        (r) => r is Conversation && ValueKey(r.id) == key,
      );
      return i < 0 ? null : i;
    },
    bottomPadding: bottomPadding,
  );
}

/// "All" / "Groups" pills above the list. The pick stays while the app lives (see chatListGroupsOnlyProvider); no unread counts on the pills.
class _FilterChips extends ConsumerWidget {
  const _FilterChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final groupsOnly = ref.watch(chatListGroupsOnlyProvider);
    final copper = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFC58B68)
        : const Color(0xFF9A5F3D);
    Widget chip(Key key, String label, bool selected, bool groups) =>
        ChoiceChip(
          key: key,
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          shape: StadiumBorder(
            side: BorderSide(
              color: selected
                  ? copper.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          selectedColor: copper.withValues(alpha: 0.25),
          onSelected: (_) =>
              ref.read(chatListGroupsOnlyProvider.notifier).set(groups),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        children: [
          chip(
            const ValueKey('filter-all'),
            l.listFilterAll,
            !groupsOnly,
            false,
          ),
          const SizedBox(width: 8),
          chip(
            const ValueKey('filter-groups'),
            l.listFilterGroups,
            groupsOnly,
            true,
          ),
        ],
      ),
    );
  }
}

/// "Pinned" / "Chats" above a group of rows, shown only while a chat is
/// pinned.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Text(
        upperCaseIn(AppLocalizations.of(context).localeName, text),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w800,
          fontSize: 11.5,
          letterSpacing: 0.7,
        ),
      ),
    );
  }
}

Future<void> _startChat(BuildContext context, WidgetRef ref) async {
  final picked = await showNewChatPage(context);
  if (picked == null || !context.mounted) return;

  final result = await ref
      .read(conversationListProvider.notifier)
      .startWith(picked.userId);
  if (!context.mounted) return;
  switch (result) {
    case Ok(:final value):
      await openConversation(
        context,
        ref,
        value,
        title: picked.displayName,
        otherUserId: picked.userId,
      );
    case Err(:final failure):
      showSisNotice(context, failure.message, isError: true);
  }
}

Future<void> _startGroup(BuildContext context, WidgetRef ref) async {
  final picked = await showNewGroupPage(context);
  if (picked == null || !context.mounted) return;

  final result = await ref
      .read(conversationListProvider.notifier)
      .startGroup(
        title: picked.title,
        memberIds: [for (final m in picked.members) m.userId],
      );
  if (!context.mounted) return;
  switch (result) {
    case Ok(:final value):
      await openConversation(
        context,
        ref,
        value,
        title: picked.title,
        group: true,
      );
    case Err(:final failure):
      showSisNotice(context, failure.message, isError: true);
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        AppLocalizations.of(context).listEmpty,
        textAlign: TextAlign.center,
      ),
    ),
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.reason, required this.onRetry});

  final String reason;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(reason, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: onRetry,
            child: Text(AppLocalizations.of(context).commonTryAgain),
          ),
        ],
      ),
    ),
  );
}

/// "Search messages" above the chat list. Typing (debounced by the
/// controller) replaces the list with [_SearchResults]; clearing it goes
/// back to the plain list.
class _ListSearchField extends ConsumerStatefulWidget {
  const _ListSearchField();

  @override
  ConsumerState<_ListSearchField> createState() => _ListSearchFieldState();
}

class _ListSearchFieldState extends ConsumerState<_ListSearchField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: TextField(
        key: const ValueKey('list-search-field'),
        controller: _controller,
        onChanged: (text) {
          ref.read(chatListSearchProvider.notifier).search(text);
          setState(() {}); // only to show/hide the clear button below
        },
        decoration: InputDecoration(
          hintText: l.listSearchHint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _controller.clear();
                    ref.read(chatListSearchProvider.notifier).clear();
                    setState(() {});
                  },
                ),
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

/// Hits across every conversation for the chat list's own search box, newest
/// first: each row names the conversation the hit is in (not the sender),
/// with its snippet's matched text highlighted.
class _SearchResults extends ConsumerWidget {
  const _SearchResults();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final state = ref.watch(chatListSearchProvider);
    final opening = ref.watch(openingMessagesProvider);
    final conversations = {
      for (final c in ref.watch(conversationListProvider).value ?? const [])
        c.id: c,
    };
    if (state.results.isEmpty) {
      return Center(child: Text(l.listNoResults));
    }
    return ListView.separated(
      itemCount: state.results.length,
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (context, i) {
        final message = state.results[i];
        final conversation = conversations[message.conversationId];
        final label = conversation == null
            ? l.listConversation
            : chatName(ref, l, conversation);
        final seed =
            conversation?.other?.userId ??
            conversation?.id ??
            message.conversationId;
        return ListTile(
          key: ValueKey('list-search-result-${message.id}'),
          leading: PersonAvatar(
            label: label,
            seed: seed,
            avatarPath:
                conversation?.avatarPath ?? conversation?.other?.avatarPath,
          ),
          title: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text.rich(
            TextSpan(
              children: _highlighted(
                chatPreviewLine(
                  l,
                  previewText(message),
                  opening: opening.any((m) => m.id == message.id),
                ),
                state.query,
                context,
              ),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Text(previewTime(message.createdAt, DateTime.now())),
          onTap: () => openConversation(
            context,
            ref,
            message.conversationId,
            title: conversation == null
                ? null
                : chatName(ref, l, conversation, listen: false),
            otherUserId: conversation?.other?.userId,
            group: conversation?.isGroup ?? false,
            searchQuery: state.query,
            searchHitId: message.id,
          ),
        );
      },
    );
  }

  /// [text] as spans, with every case-insensitive occurrence of [query]
  /// styled as a highlight.
  List<TextSpan> _highlighted(String text, String query, BuildContext context) {
    final offsets = matchOffsets(text, query);
    if (offsets.isEmpty) return [TextSpan(text: text)];
    final length = query.trim().length;
    final highlight = TextStyle(
      fontWeight: FontWeight.w800,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
    );
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final start in offsets) {
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start)));
      }
      spans.add(
        TextSpan(text: text.substring(start, start + length), style: highlight),
      );
      cursor = start + length;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return spans;
  }
}

/// Nothing for the first 500 ms (no flash), then the loading logo.
class _LateLoadingLogo extends StatefulWidget {
  const _LateLoadingLogo();

  @override
  State<_LateLoadingLogo> createState() => _LateLoadingLogoState();
}

class _LateLoadingLogoState extends State<_LateLoadingLogo> {
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_show) {
      return const Center(child: SisLoadingLogo(size: 40));
    }
    return const SizedBox.shrink();
  }
}

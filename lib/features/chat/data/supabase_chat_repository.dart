import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/postgrest_retry.dart';
import '../../../data/realtime_channels.dart';
import '../../auth/domain/member.dart';
import '../domain/attachment.dart';
import '../domain/attachment_ref.dart';
import '../domain/locked_files.dart';
import 'rust_chat_file_crypto.dart';
import '../domain/chat_repository.dart';
import '../domain/conversation.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/group_colors.dart';
import '../domain/join_cancellable.dart';
import '../domain/group_event.dart';
import '../domain/group_member.dart';
import '../domain/file_attachment.dart';
import '../domain/group_settings.dart';
import '../domain/link_preview.dart';
import '../domain/message.dart';
import '../domain/message_opener.dart';
import '../domain/message_store.dart';
import '../domain/poll.dart';
import '../domain/read_marks.dart';
import '../domain/shared_contact.dart';
import '../domain/shared_location.dart';
import 'chat_rows.dart';
import '../domain/sticker.dart';
import '../domain/video.dart';
import '../domain/voice.dart';
import 'link_image_shrink.dart';

/// [ChatRepository] backed by Supabase Postgres and Realtime.
///
/// Row-level security decides what any of these queries return; nothing here
/// filters for authorisation. A refusal arrives as a [PostgrestException] with
/// SQLSTATE 42501 and is reported as [DeniedFailure].
final class SupabaseChatRepository
    implements
        ChatRepository,
        JoinCancellable,
        HiddenChatRepository,
        DirectPeerRepository {
  @override
  Set<String> hiddenChats = const {};

  SupabaseChatRepository(
    this._client, {
    AttachmentCache? cache,
    this._opener,
    this._onRejoin,
    this._crypto = const RustChatFileCrypto(),
  }) : _cache = cache ?? const _NoCache();

  final SupabaseClient _client;
  final AttachmentCache _cache;
  final ChatFileCrypto _crypto;
  // Photos that have no small copy (<path>.s): asked for once per app run.
  final _noThumb = <String>{};

  /// Opens locked texts of rows read from the server (null: rows pass as they are).
  final MessageOpener? _opener;

  /// Called each time a message channel re-joins after a dropped connection (rows sent meanwhile never arrived on it).
  final void Function()? _onRejoin;

  /// Joins of single-chat channels that are still out, by conversation id: [cancelJoin] ends one.
  final _pendingJoins = <String, Completer<void>>{};

  /// Ends the join of [conversationId]'s channel if it is still out (the screen closed first): the timeout timer stops, the channel is left, nothing is delivered. No effect once the join has answered.
  @override
  void cancelJoin(String conversationId) {
    final c = _pendingJoins.remove(conversationId);
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Live rows are opened one after the other so they keep their order.
  Future<void> _tail = Future<void>.value();

  Future<List<Message>> _open(List<Message> rows, {bool fresh = false}) =>
      _opener?.open(rows, fresh: fresh) ?? Future.value(rows);

  /// A page of [chat] only; rows of other chats are noted for paging.
  Future<List<Message>> _page(
    String chat,
    List<Map<String, dynamic>> rows,
  ) async => withLeftOut(
    await _open(rowsOfChat(chat, rows).map(_toMessage).toList()),
    [
      for (final r in rows)
        if (r['conversation_id'] != chat)
          DateTime.parse(r['created_at'] as String).toLocal(),
    ],
  );

  /// The cap of the shared photos and links reads; a conversation screen reads
  /// pages instead (see [messagePageSize]).
  static const _historyLimit = 500;

  /// How many messages [messagesAround] fetches on each side of the anchor.
  static const _aroundWindow = 50;

  String? get _uid => _client.auth.currentUser?.id;

  Failure _asFailure(Object e) => switch (e) {
    PostgrestException(:final code) when code == '42501' =>
      const DeniedFailure(),
    // Storage refuses a non-member and reports a missing object alike; both
    // mean "not yours to see" or "gone", never raw SDK text on screen.
    StorageException(:final statusCode)
        when statusCode == '401' || statusCode == '403' =>
      const DeniedFailure(),
    StorageException() => NetworkFailure.localized(
      (s) => s.failPhotoUnavailable,
    ),
    _ => readableFailure(e),
  };

  /// [_asFailure] for a send: a server that is only busy now, or an expired sign-in, is told apart from a refusal first (storage answers both alike), so the send queue waits instead of giving up.
  Failure _sendFailure(Object e) =>
      serverBusy(e) == null ? _asFailure(e) : readableFailure(e);

  @override
  Future<Result<List<Member>>> members() async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    try {
      // profiles_public is readable to the same people profiles_read allows
      // (a contact, or someone the caller shares a conversation with); its
      // avatar_path is additionally null when the picture's own owner has
      // hidden it from this caller.
      final rows = await _client
          .rpc('profiles_public', params: const {}, get: true)
          .neq('user_id', me)
          .select('user_id, display_name, tag, avatar_path')
          .order('display_name')
          .retriedOnce();
      return Ok([for (final row in rows) Member.fromRow(row)]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<int>> unreadTotal() async {
    try {
      final n = await _client.rpc('unread_total');
      return Ok(n as int);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    try {
      // One database call (RLS scopes every part to the caller) returns
      // members, titles, archive/pin/hide marks, names, previews and unread.
      // GET (read-only STABLE function) so a network error retries once.
      final data = Map<String, dynamic>.from(
        await _client.rpc('chat_list_v2', params: {}, get: true).retriedOnce()
            as Map,
      );
      List<Map<String, dynamic>> rows(String key) =>
          (data[key] as List).cast<Map<String, dynamic>>();
      final memberRows = rows('members');
      final conversationRows = rows('conversations');
      final archivedIds = {
        for (final row in rows('archives')) row['conversation_id'] as String,
      };
      final pinnedIds = {
        for (final row in rows('pins')) row['conversation_id'] as String,
      };
      // Absent from an older server answer: nothing marked.
      final markedUnreadIds = {
        for (final row
            in (data['marked_unread'] as List? ?? const [])
                .cast<Map<String, dynamic>>())
          row['conversation_id'] as String,
      };

      final hiddenIds = {
        for (final row in rows('hides')) row['conversation_id'] as String,
      };
      final titleById = {
        for (final row in conversationRows)
          row['id'] as String: row['title'] as String?,
      };
      final avatarPathById = {
        for (final row in conversationRows)
          row['id'] as String: row['avatar_path'] as String?,
      };
      final pinnedMessageById = {
        for (final row in conversationRows)
          row['id'] as String: row['pinned_message_id'] as String?,
      };
      final systemById = {
        for (final row in conversationRows)
          row['id'] as String: row['system'] == true,
      };
      final adminChatById = {
        for (final row in conversationRows)
          row['id'] as String: row['admin_chat'] == true,
      };
      final staffKeyById = {
        for (final row in conversationRows)
          row['id'] as String: row['staff_key'] as String?,
      };
      final closedById = {
        for (final row in conversationRows)
          row['id'] as String: row['closed_at'] != null,
      };
      final settingsById = {
        for (final row in conversationRows)
          row['id'] as String: GroupSettings(
            membersCanSetAvatar: row['members_can_set_avatar'] == true,
            membersCanAdd: row['members_can_add'] == true,
            newMembersSeeHistory: row['new_members_see_history'] != false,
            membersCanPin: row['members_can_pin'] != false,
            debugChat: row['debug_chat'] == true,
          ),
      };

      final otherByConversation = <String, String>{};
      // Colour slots of the people in each group, and every other member's id
      // (named below, so a group's preview can name its sender).
      final slotByConversation = <String, Map<String, int>>{};
      final otherIds = <String>{};
      // The caller's own left_at, per conversation. A member who left and
      // was later re-added can hold more than one row for the same
      // conversation (the old row is kept, never rewritten): a current row
      // (left_at null) always wins over a past one, and among only-past
      // rows the most recent left_at wins.
      final myLeftAtByConversation = <String, DateTime?>{};

      // Groups where the caller is a CURRENT admin (their current row has role 'admin').
      final adminOf = <String>{};
      for (final row in memberRows) {
        final userId = row['user_id'] as String;
        final conversationId = row['conversation_id'] as String;
        if (userId != me) {
          otherIds.add(userId);
          (slotByConversation[conversationId] ??= {})[userId] =
              row['color_slot'] as int? ?? 0;
          otherByConversation[conversationId] = userId;
          continue;
        }
        final leftAt = row['left_at'] == null
            ? null
            : DateTime.parse(row['left_at'] as String);
        final known = myLeftAtByConversation[conversationId];
        if (leftAt == null && row['role'] == 'admin') {
          adminOf.add(conversationId);
        }
        final knownIsCurrent =
            myLeftAtByConversation.containsKey(conversationId) && known == null;
        if (knownIsCurrent) continue; // a current row already wins outright
        if (leftAt == null || known == null || leftAt.isAfter(known)) {
          myLeftAtByConversation[conversationId] = leftAt;
        }
      }
      // A group is listed by its title, so it needs no "other" member; only
      // 1:1 conversations do.
      final conversationIds = {...titleById.keys, ...otherByConversation.keys};
      if (conversationIds.isEmpty) {
        hiddenChats = const {};
        return const Ok([]);
      }

      final profileRows = rows('profiles');
      // One preview row per conversation, from a view that does the DISTINCT
      // ON in the database (a bounded scan lost quiet chats' previews).
      final recent = rows('previews');
      // Only conversations with something unread come back.
      final unreadRows = rows('unread');
      final nameByUser = {
        for (final row in profileRows)
          row['user_id'] as String: row['display_name'] as String,
      };
      final avatarByUser = {
        for (final row in profileRows)
          row['user_id'] as String: row['avatar_path'] as String?,
      };
      final previewBy = <String, ({String body, DateTime at, String sender})>{
        for (final row in recent)
          row['conversation_id'] as String: (
            // An image may be sent without a caption, and an empty preview
            // would read as "no messages" while hiding a real one.
            // Exactly one of the two set is a forged row: show it locked.
            body: (row['has_ciphertext'] == true) != (row['olm_type'] != null)
                ? lockedBodyPlaceholder
                : row['deleted'] != null
                ? deletedPreviewText
                : row['sticker_id'] != null
                ? stickerPreviewText
                : row['sticker_album'] == true
                ? stickerAlbumPreviewText
                : row['poll'] == true
                ? pollPreview(row['body'] as String)
                : row['location_lat'] != null
                ? locationPreviewText
                : row['contact'] == true
                ? contactPreview(row['body'] as String)
                : row['attachment_mime'] == voiceMime &&
                      row['attachment_duration_ms'] != null
                ? voicePreview
                : row['attachment_duration_ms'] != null
                ? videoPreview
                : row['attachment_name'] != null
                ? filePreview(row['attachment_name'] as String)
                : adminChatById[row['conversation_id']] == true
                ? (row['admin_msg'] == null
                      ? (row['body'] as String).split('\n').first
                      : adminPreviewPrefix +
                            jsonEncode(
                              // a sales reply never puts its amount in the list
                              '${row['admin_msg']['k']}'.startsWith('sales')
                                  ? {'k': row['admin_msg']['k']}
                                  : row['admin_msg'],
                            ))
                : (row['body'] as String).isNotEmpty
                ? row['body'] as String
                : (row['attachment_path'] == null ? '' : 'Photo'),
            at: DateTime.parse(row['created_at'] as String),
            sender: row['sender_id'] as String,
          ),
      };
      final unreadBy = {
        for (final row in unreadRows)
          row['conversation_id'] as String: row['unread'] as int,
      };

      final conversations = [
        for (final id in conversationIds)
          Conversation(
            id: id,
            title: titleById[id],
            other: titleById[id] != null || otherByConversation[id] == null
                ? null
                : Member(
                    userId: otherByConversation[id]!,
                    displayName: nameByUser[otherByConversation[id]!] ?? '',
                    avatarPath: avatarByUser[otherByConversation[id]!],
                  ),
            lastMessage: previewBy[id]?.body,
            lastMessageAt: previewBy[id]?.at,
            lastSenderId: previewBy[id]?.sender,
            unread: unreadBy[id] ?? 0,
            avatarPath: avatarPathById[id],
            hasLeft: myLeftAtByConversation[id] != null,
            isClosed: closedById[id] ?? false,
            isSystem: systemById[id] ?? false,
            isAdminChat: adminChatById[id] ?? false,
            staffKey: staffKeyById[id],
            settings: settingsById[id] ?? const GroupSettings(),
            archived: archivedIds.contains(id),
            pinned: pinnedIds.contains(id),
            markedUnread: markedUnreadIds.contains(id),
            pinnedMessageId: pinnedMessageById[id],
            isAdmin: adminOf.contains(id),
            senders: titleById[id] == null
                ? const {}
                : {
                    for (final e
                        in (slotByConversation[id] ?? const <String, int>{})
                            .entries)
                      e.key: GroupVoice(nameByUser[e.key] ?? '', e.value),
                  },
          ),
      ];
      // A chat the member deleted for themselves stays off the list until
      // something readable arrives in it again.
      hiddenChats = {
        for (final c in conversations)
          if (hiddenIds.contains(c.id) && c.lastMessageAt == null && !c.hasLeft)
            c.id,
      };
      conversations.removeWhere(
        (c) => hiddenIds.contains(c.id) && c.lastMessageAt == null,
      );
      // Conversations with no messages yet sort last.
      conversations.sort((a, b) {
        final at = a.lastMessageAt, bt = b.lastMessageAt;
        if (at == null && bt == null) return 0;
        if (at == null) return 1;
        if (bt == null) return -1;
        return bt.compareTo(at);
      });
      return Ok(conversations);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  static const _messageColumns =
      'id, conversation_id, sender_id, body, created_at, attachment_path, attachment_preview, deleted, deleted_by, deleted_by_admin, reply_to, forwarded, edited_at, poll, contact, attachment_name, attachment_mime, attachment_size, attachment_duration_ms, location_lat, location_lng, attachment_waveform, voice_transcript, sticker_id, sticker_album_id, sticker_album, photo_group, link_preview, admin_msg, ciphertext, olm_type';

  /// The columns of a page read (open chat): the tiny photo preview rides
  /// along, so a photo's bubble has its final size at the first paint (a few
  /// hundred bytes, and only photo rows have one).
  static const _pageColumns = _messageColumns;

  // The other member of a one-to-one chat the list no longer shows: a message still waiting for it needs them.
  @override
  Future<Result<String>> directPeer(String conversationId) async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    try {
      final chats = await _client
          .from('conversations')
          .select('title, system, admin_chat')
          .eq('id', conversationId)
          .retriedOnce();
      if (chats.isEmpty ||
          chats.first['title'] != null ||
          chats.first['system'] == true ||
          chats.first['admin_chat'] == true) {
        return const Err(DeniedFailure());
      }
      final members = await _client
          .from('conversation_members')
          .select('user_id, left_at')
          .eq('conversation_id', conversationId)
          .retriedOnce();
      final current = <String>{
        for (final row in members)
          if (row['left_at'] == null) row['user_id'] as String,
      };
      if (!current.remove(me) || current.length != 1) {
        return const Err(DeniedFailure());
      }
      return Ok(current.single);
    } catch (e) {
      return Err(_sendFailure(e));
    }
  }

  @override
  Future<Result<List<Member>>> conversationMembers(
    String conversationId,
  ) async {
    try {
      // RLS returns these rows only to a member of the conversation.
      final rows = await _client
          .from('conversation_members')
          .select('user_id')
          .eq('conversation_id', conversationId)
          .retriedOnce();
      final ids = [for (final r in rows) r['user_id'] as String];
      if (ids.isEmpty) return const Ok([]);
      final profiles = await _client
          .rpc('profiles_public', params: const {}, get: true)
          .inFilter('user_id', ids)
          .select('user_id, display_name, tag, avatar_path')
          .order('display_name', ascending: true)
          .retriedOnce();
      return Ok([for (final p in profiles) Member.fromRow(p)]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<GroupMember>>> groupRoster(String conversationId) async {
    try {
      final convRows = await _client
          .from('conversations')
          .select('title')
          .eq('id', conversationId)
          .retriedOnce();
      // RLS (was_member) makes a conversation invisible to a caller who was
      // never a member of it -- convRows is empty in that case. A 1:1 has no
      // title -- groupRoster is for groups only.
      if (convRows.isEmpty || convRows.first['title'] == null) {
        return const Err(DeniedFailure());
      }
      // RLS returns these rows only to a caller who is or was in the
      // conversation, current members and past ones alike -- exactly what
      // the roster's "left" section needs. A rejoined person can hold more
      // than one row for this conversation (the old one is kept, never
      // rewritten -- see the server migration's own header comment); the
      // roster shows each PERSON once, so those collapse below to their
      // current row if they still have one, else their most recent past
      // row (security-lead F10) -- the same "current wins, else latest
      // left_at" rule the server's own mark_read uses.
      final rows = await _client
          .from('conversation_members')
          .select('user_id, role, left_at, left_reason, color_slot')
          .eq('conversation_id', conversationId)
          .retriedOnce();
      final byUser = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        final userId = row['user_id'] as String;
        final leftAt = row['left_at'] as String?;
        final existing = byUser[userId];
        if (existing == null) {
          byUser[userId] = row;
          continue;
        }
        final existingLeftAt = existing['left_at'] as String?;
        if (existingLeftAt == null) continue; // a current row already wins
        if (leftAt == null ||
            DateTime.parse(leftAt).isAfter(DateTime.parse(existingLeftAt))) {
          byUser[userId] = row;
        }
      }
      final ids = byUser.keys.toList();
      if (ids.isEmpty) return const Ok([]);
      final profiles = await _client
          .rpc('profiles_public', params: const {}, get: true)
          .inFilter('user_id', ids)
          .select('user_id, display_name, tag, avatar_path')
          .retriedOnce();
      final byId = {for (final p in profiles) p['user_id'] as String: p};
      return Ok([
        for (final row in byUser.values)
          GroupMember(
            member: Member(
              userId: row['user_id'] as String,
              displayName:
                  byId[row['user_id']]?['display_name'] as String? ?? '',
              tag: byId[row['user_id']]?['tag'] as String?,
              avatarPath: byId[row['user_id']]?['avatar_path'] as String?,
            ),
            isAdmin: row['role'] == 'admin',
            colorSlot: row['color_slot'] as int? ?? 0,
            leftReason: row['left_at'] == null
                ? null
                : (row['left_reason'] == 'removed'
                      ? LeftReason.removed
                      : LeftReason.left),
          ),
      ]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> leaveGroup(String conversationId) async {
    try {
      await _client.rpc(
        'leave_group',
        params: {'conversation': conversationId},
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> removeMember(
    String conversationId,
    String memberId,
  ) async {
    try {
      await _client.rpc(
        'remove_member',
        params: {'conversation': conversationId, 'member': memberId},
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> addMembers(
    String conversationId,
    List<String> memberIds, {
    required bool withHistory,
  }) async {
    try {
      await _client.rpc(
        'add_members',
        params: {
          'conversation': conversationId,
          'members': memberIds,
          'with_history': withHistory,
        },
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> setAdmin(
    String conversationId,
    String memberId, {
    required bool isAdmin,
  }) async {
    try {
      await _client.rpc(
        'set_admin',
        params: {
          'conversation': conversationId,
          'member': memberId,
          'is_admin': isAdmin,
        },
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<GroupEvent>>> groupEvents(String conversationId) async {
    try {
      // group_events_read scopes this to a current admin of the conversation;
      // anyone else, and any 1:1, simply gets no rows -- never a refusal.
      final rows = await _client
          .from('group_events')
          .select('id, conversation_id, kind, actor_id, subject_id, created_at')
          .eq('conversation_id', conversationId)
          .retriedOnce();
      return Ok([
        for (final row in rows)
          GroupEvent(
            id: row['id'] as String,
            conversationId: row['conversation_id'] as String,
            kind: switch (row['kind'] as String) {
              'removed' => GroupEventKind.removed,
              'added' => GroupEventKind.added,
              _ => GroupEventKind.left,
            },
            subjectId: row['subject_id'] as String,
            actorId: row['actor_id'] as String?,
            createdAt: DateTime.parse(row['created_at'] as String),
          ),
      ]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> sharedMedia(String conversationId) async {
    try {
      final rows = await _client
          .from('messages')
          .select(_messageColumns)
          .eq('conversation_id', conversationId)
          .not('attachment_path', 'is', null)
          .filter('attachment_name', 'is', null)
          // Newest first with a cap: what is lost is the oldest.
          .order('created_at', ascending: false)
          .limit(_historyLimit)
          .retriedOnce();
      return Ok([
        // A locked row does not tell the server what it holds: sorted out here.
        for (final m in await _open(
          rowsOfChat(conversationId, rows).map(_toMessage).toList(),
        ))
          if (m.isPhoto) m,
      ]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> sharedLinks(String conversationId) async {
    try {
      // A coarse filter in the database; linkSegments decides what a link is.
      final rows = await _client
          .from('messages')
          .select(_messageColumns)
          .eq('conversation_id', conversationId)
          .or('body.ilike.*http://*,body.ilike.*https://*,body.ilike.*www.*')
          .order('created_at', ascending: false)
          .limit(_historyLimit)
          .retriedOnce();
      return Ok(
        await _open(rowsOfChat(conversationId, rows).map(_toMessage).toList()),
      );
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> markRead(String conversationId) async {
    try {
      await _client.rpc('mark_read', params: {'conversation': conversationId});
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> messages(String conversationId) async {
    try {
      final rows = await _client
          .from('messages')
          .select(_pageColumns)
          .eq('conversation_id', conversationId)
          // Read NEWEST-first with a cap, then reverse. PostgREST truncates a
          // response at max_rows, and an ascending read would silently drop
          // the most recent messages -- a conversation frozen in the past,
          // which reads as working. Dropping the oldest is the honest
          // truncation.
          .order('created_at', ascending: false)
          .limit(messagePageSize)
          .retriedOnce();
      // The interface documents oldest-first, which is also what the screen
      // renders. One newest page; older history is paged with messagesAround.
      return Ok(await _page(conversationId, rows.reversed.toList()));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Map<String, Uint8List>>> attachmentPreviews(
    List<String> messageIds,
  ) async {
    if (messageIds.isEmpty) return const Ok({});
    try {
      final rows = await _client
          .from('messages')
          .select('id, attachment_preview')
          .inFilter('id', messageIds)
          .not('attachment_preview', 'is', null)
          .retriedOnce();
      return Ok({
        for (final row in rows)
          row['id'] as String: ?_preview(row['attachment_preview']),
      });
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    final trimmed = body.trim();
    if (!isSendableBody(trimmed)) {
      return const Err(DeniedFailure());
    }
    try {
      // created_at is withheld by the column-level grant; the server
      // assigns it, and returns the row so the caller need not wait for
      // the Realtime echo to display it. id comes from the caller
      // (randomMessageId) so a retried send after a lost answer is
      // idempotent -- see the unique_violation branch below.
      final card = await _uploadLinkPicture(preview);
      final row = await _client
          .from('messages')
          .insert({
            'id': id,
            'conversation_id': conversationId,
            'sender_id': me,
            'body': trimmed,
            'reply_to': ?replyTo,
            if (card != null) 'link_preview': card.toJson(),
          })
          .select(_messageColumns)
          .single();
      final foreign = foreignAnswer(conversationId, row);
      if (foreign != null) return Err(foreign);
      return Ok((await _open([_toMessage(row)])).first);
    } on PostgrestException catch (e) {
      if (e.code == 'LNKP1' && preview != null) {
        // Somebody else signed in meanwhile: they must not send this text.
        if (_uid != me) return const Err(DeniedFailure());
        // The server refused the card: send the text with the card minus its
        // picture, or with no card if it had no picture. A card never blocks
        // the text, and the second call cannot loop.
        final hadPicture = preview.preview.imagePath != null;
        return send(
          id: id,
          conversationId: conversationId,
          body: body,
          replyTo: replyTo,
          preview: hadPicture
              ? LinkPreviewDraft(preview: preview.preview.withImagePath(null))
              : null,
        );
      }
      if (e.code == '23505') {
        // This id is already stored: an earlier attempt's insert reached
        // the server but its answer was lost. Read it back and accept it
        // as ours only if it truly is -- same sender, same conversation,
        // same text -- never on trust alone.
        try {
          final row = await _client
              .from('messages')
              .select(_messageColumns)
              .eq('id', id)
              .maybeSingle()
              .retriedOnce();
          // No row visible: either it truly is not there, or RLS is hiding
          // a row this sender cannot see -- both read as "not yours", never
          // a network failure.
          if (row == null) return const Err(DeniedFailure());
          final isOurs =
              row['sender_id'] == me &&
              row['conversation_id'] == conversationId &&
              row['body'] == trimmed &&
              (replyTo == null || row['reply_to'] == replyTo);
          if (!isOurs) return const Err(DeniedFailure());
          return Ok((await _open([_toMessage(row)])).first);
        } catch (e2) {
          return Err(_sendFailure(e2));
        }
      }
      return Err(_sendFailure(e));
    } catch (e) {
      return Err(_sendFailure(e));
    }
  }

  @override
  Future<Result<Stream<Message>>> incoming(String conversationId) => _inserts(
    'messages:$conversationId',
    PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'conversation_id',
      value: conversationId,
    ),
    only: conversationId,
  );

  @override
  Future<Result<Stream<Message>>> incomingAll() =>
      _inserts('messages:all', null);

  /// Subscribes to message inserts on [topic], optionally narrowed by
  /// [filter]. Without a filter every insert the caller may SELECT arrives:
  /// Realtime re-checks the read policy per subscriber.
  Future<Result<Stream<Message>>> _inserts(
    String topic,
    PostgresChangeFilter? filter, {
    String? only,
  }) async {
    final channel = _client.channel(topic);
    final controller = StreamController<Message>();
    final cancel = Completer<void>();
    if (only != null) _pendingJoins[only] = cancel;

    // Inserts are new messages; updates are deletions for everyone, which
    // arrive as the wiped row.
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'messages',
      filter: filter,
      callback: (payload) {
        if (controller.isClosed) return;
        final row = payload.newRecord;
        // An event the server could not authorise (a channel still open
        // after its account signed out) carries no row: there is nothing
        // to show, and a throw here would escape the Realtime client.
        if (row['id'] == null) return;
        // A chat's own stream takes only that chat's rows.
        if (only != null && rowsOfChat(only, [row]).isEmpty) return;
        final message = _toMessage(row);
        _tail = _tail
            .then((_) async {
              final opened = await _open([message], fresh: true);
              if (!controller.isClosed) controller.add(opened.first);
            })
            .catchError((_) {});
      },
    );
    // A row that waited for its session and is now open goes out again.
    final reopened = _opener?.reopened.listen((m) {
      if (!controller.isClosed && (only == null || m.conversationId == only)) {
        controller.add(m);
      }
    });
    controller.onCancel = () {
      unawaited(reopened?.cancel());
      leaveChannel(_client, channel);
    };

    try {
      // A dead subscription must fail loudly rather than hang the screen.
      await joinChannel(channel, onRejoin: _onRejoin, cancelled: cancel.future);
      if (only != null && identical(_pendingJoins[only], cancel)) {
        _pendingJoins.remove(only);
      }
    } catch (e) {
      if (only != null && identical(_pendingJoins[only], cancel)) {
        _pendingJoins.remove(only);
      }
      if (e is JoinCancelled) {
        leaveChannel(_client, channel, controller);
        return Err(NetworkFailure.localized((s) => s.failCanceled));
      }

      // An unreachable server throws an SDK type (WebSocketChannelException,
      // SocketException, TimeoutException). Left unmapped it would be printed
      // on screen verbatim.
      leaveChannel(_client, channel, controller);
      return Err(_asFailure(e));
    }
    // The controller buffers anything that lands before the caller listens.
    return Ok(controller.stream);
  }

  @override
  Future<Result<String>> startDirectConversation(String otherUserId) async {
    try {
      final id = await _client.rpc(
        'start_direct_conversation',
        params: {'other_user': otherUserId},
      );
      if (id is! String) {
        return const Err(DeniedFailure());
      }
      return Ok(id);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<String>> startGroupConversation({
    required String title,
    required List<String> memberIds,
  }) async {
    try {
      final id = await _client.rpc(
        'start_group_conversation',
        params: {'title': title.trim(), 'members': memberIds},
      );
      if (id is! String) return const Err(DeniedFailure());
      return Ok(id);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> setGroupAvatar(
    String conversationId,
    PickedImage? image, {
    String? previousPath,
  }) async {
    // Set once the upload actually succeeds, so a failed upload is never
    // "cleaned up" (there is nothing there to clean up).
    String? uploaded;
    try {
      String? path;
      if (image != null) {
        path =
            'group/$conversationId/${DateTime.now().microsecondsSinceEpoch}.${image.extension}';
        await _client.storage
            .from('avatars')
            .uploadBinary(
              path,
              image.bytes,
              fileOptions: FileOptions(contentType: image.contentType),
            );
        uploaded = path;
      }
      // The server's own record of the previous path, not the caller's --
      // the two can drift, and only the server's is ever right.
      final removed = await _client.rpc(
        'set_group_avatar',
        params: {'conversation': conversationId, 'path': path},
      ) as String?;
      if (removed != null) {
        try {
          await _client.storage.from('avatars').remove([removed]);
        } catch (_) {
          // Best-effort: the reference is already gone.
        }
      }
      return const Ok(null);
    } on PostgrestException catch (e) {
      // The server ran and definitely refused: the transaction rolled back,
      // so the upload (if any) points nowhere a row will ever read, and
      // removing it now is safe.
      if (uploaded != null) await _removeOrphanedAvatar(uploaded);
      // Not a member of a group, or the conversation is a 1:1.
      if (e.code == '22023') return const Err(DeniedFailure());
      return Err(_asFailure(e));
    } catch (e) {
      // Unreachable server, a dropped connection, a timeout: the RPC may have
      // committed and only the reply was lost. Deleting here could delete a
      // picture the server already started serving to everyone else -- worse
      // than leaving a possible orphan behind, so this never cleans up.
      return Err(_asFailure(e));
    }
  }

  /// Best-effort cleanup of an avatar object whose write to `profiles` or
  /// `conversations` never happened -- an unreachable server here already
  /// means offline, not a second failure to report.
  Future<void> _removeOrphanedAvatar(String path) async {
    try {
      await _client.storage.from('avatars').remove([path]);
    } catch (_) {}
  }

  @override
  Future<Result<Message>> sendImage({
    required String conversationId,
    required PickedImage image,
    String body = '',
    String? replyTo,
  }) async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    try {
      // A retried send finds its stored row first, so no orphan upload is made (a client may not delete storage objects).
      if (image.id != null) {
        final known = await _storedPhoto(
          me,
          conversationId,
          image,
          body,
          replyTo,
        );
        if (known != null) return known;
      }
      // The conversation id is the FIRST path segment on purpose: the storage
      // policy reads it back and asks the same membership question the table
      // policies ask, instead of inventing a second rule that could drift.
      final path =
          '$conversationId/${DateTime.now().microsecondsSinceEpoch}'
          '-${me.substring(0, 8)}.${image.extension}';
      await _client.storage
          .from('attachments')
          .uploadBinary(
            path,
            image.bytes,
            fileOptions: FileOptions(contentType: image.contentType),
          );
      await _uploadNotificationPicture(path, image.bytes);
      await _uploadSmallPicture(path, image.bytes);

      Map<String, dynamic> row;
      try {
        row = await _client
            .from('messages')
            .insert({
              'id': ?image.id,
              'conversation_id': conversationId,
              'sender_id': me,
              'body': body.trim(),
              'attachment_path': path,
              'reply_to': ?replyTo,
              'photo_group': ?image.photoGroup,
              if (image.forwarded) 'forwarded': true,
              if (image.preview case final preview?)
                'attachment_preview': base64Encode(preview),
            })
            .select(_messageColumns)
            .single();
      } on PostgrestException catch (e) {
        // The same id was stored by a try running at the same moment.
        if (e.code != '23505' || image.id == null) rethrow;
        final known = await _storedPhoto(
          me,
          conversationId,
          image,
          body,
          replyTo,
        );
        // No row visible although the id is taken: RLS hides it, not yours.
        return known ?? const Err(DeniedFailure());
      }
      final foreign = foreignAnswer(conversationId, row);
      if (foreign != null) return Err(foreign);
      // The sender already has the photo: never download it back. Kept under
      // the stored path (a retried send's row names its first upload).
      await _cache.write(
        row['attachment_path'] as String? ?? path,
        image.bytes,
      );
      return Ok((await _open([_toMessage(row)])).first);
    } catch (e) {
      return Err(_sendFailure(e));
    }
  }

  /// The message already stored under the photo's own id, as a result: Ok when it is ours (same sender, conversation, caption, reply and album; the path is not compared), Err(DeniedFailure) when the id belongs to something else, null when nothing is stored yet. The sender already has the photo, so its bytes are cached under the stored path.
  Future<Result<Message>?> _storedPhoto(
    String me,
    String conversationId,
    PickedImage image,
    String body,
    String? replyTo,
  ) async {
    final stored = await _client
        .from('messages')
        .select(_messageColumns)
        .eq('id', image.id!)
        .maybeSingle()
        .retriedOnce();
    if (stored == null) return null;
    if (stored['sender_id'] != me ||
        stored['conversation_id'] != conversationId ||
        stored['body'] != body.trim() ||
        stored['reply_to'] != replyTo ||
        stored['photo_group'] != image.photoGroup) {
      return const Err(DeniedFailure());
    }
    final path = stored['attachment_path'] as String?;
    if (path != null) await _cache.write(path, image.bytes);
    return Ok((await _open([_toMessage(stored)])).first);
  }

  /// The small picture a notification shows for this photo, stored next to it as `<path>.t` (the name a video's thumbnail has) BEFORE the message row exists, so the push the insert triggers can find it. Best effort: a photo without one is simply announced as text.
  Future<void> _uploadNotificationPicture(String path, Uint8List bytes) async {
    try {
      final small = await shrinkLinkImage(bytes, width: 480, maxBytes: 65536);
      if (small == null) return;
      await _client.storage
          .from('attachments')
          .uploadBinary(
            '$path.t',
            small,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } catch (e) {
      log(
        'sendImage: notification picture not stored: ${e.runtimeType}',
        name: 'sis.data',
        level: 900,
      );
    }
  }

  /// The small picture the bubble, album and media tab show, stored next to the photo as `<path>.s` BEFORE the message row exists. Best effort: a photo without one is shown from the full file.
  Future<void> _uploadSmallPicture(String path, Uint8List bytes) async {
    try {
      final small = await shrinkToLongSide(bytes);
      if (small == null) return;
      await _client.storage
          .from('attachments')
          .uploadBinary(
            '$path.s',
            small,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } catch (e) {
      log(
        'sendImage: small picture not stored: ${e.runtimeType}',
        name: 'sis.data',
        level: 900,
      );
    }
  }

  @override
  Future<Result<Uint8List>> attachmentBytes(String attachmentPath) async {
    final cached = await _cache.read(attachmentPath);
    if (cached != null) return Ok(cached);
    try {
      // Straight from the private bucket under the same storage policy as a
      // signed URL: members of the conversation only.
      final bytes = await _stored(attachmentPath);
      await _cache.write(attachmentPath, bytes);
      return Ok(bytes);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  /// The readable bytes of the stored file [ref]: a locked one is opened here with its own key, and one that does not open is an error, never a broken picture.
  Future<Uint8List> _stored(String ref) async {
    final at = AttachmentRef.parse(ref);
    final bytes = await _client.storage.from('attachments').download(at.path);
    return at.key == null ? bytes : await _crypto.open(at, bytes);
  }

  @override
  Future<Result<Uint8List?>> attachmentThumbBytes(String attachmentPath) async {
    if (_noThumb.contains(attachmentPath)) return const Ok(null);
    final thumbPath = AttachmentRef.parse(attachmentPath)
        .beside('.s')
        .toString();
    final cached = await _cache.read(thumbPath);
    if (cached != null) return Ok(cached);
    try {
      final bytes = await _stored(thumbPath);
      await _cache.write(thumbPath, bytes);
      return Ok(bytes);
    } on StorageException catch (e) {
      // Only a missing object means "no small copy"; any other storage error is retried later.
      final missing =
          e.statusCode == '404' || e.message.contains('"error":"not_found"');
      if (!missing) return Err(_asFailure(e));
      _noThumb.add(attachmentPath);
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Uint8List>> linkImageBytes(String imagePath) async {
    final cached = await _cache.read(imagePath);
    if (cached != null) return Ok(cached);
    try {
      final bytes = await _client.storage
          .from('link-previews')
          .download(imagePath);
      await _cache.write(imagePath, bytes);
      return Ok(bytes);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  /// Uploads the card picture (if any). A failed upload drops the picture,
  /// never the card; a 409 stays only if the object is our own picture.
  Future<LinkPreview?> _uploadLinkPicture(LinkPreviewDraft? draft) async {
    if (draft == null) return null;
    final path = draft.preview.imagePath;
    final bytes = draft.image;
    if (path == null || bytes == null) {
      return draft.preview.withImagePath(null);
    }
    try {
      await _client.storage
          .from('link-previews')
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      // A 409 (a retried send) is ours only if the object at the path is our
      // own picture; someone else's object there means no picture, because
      // the server accepts a picture only from the sender who uploaded it.
      if (e.statusCode != '409') return draft.preview.withImagePath(null);
      try {
        final there = await _client.storage
            .from('link-previews')
            .download(path);
        var same = there.length == bytes.length;
        for (var i = 0; same && i < there.length; i++) {
          same = there[i] == bytes[i];
        }
        if (!same) return draft.preview.withImagePath(null);
      } catch (_) {
        return draft.preview.withImagePath(null);
      }
    } catch (_) {
      return draft.preview.withImagePath(null);
    }
    await _cache.write(path, bytes);
    return draft.preview;
  }

  @override
  Future<Result<Uint8List>> avatarBytes(String avatarPath) async {
    final cached = await _cache.read(avatarPath);
    if (cached != null) return Ok(cached);
    try {
      final bytes = await _client.storage.from('avatars').download(avatarPath);
      await _cache.write(avatarPath, bytes);
      return Ok(bytes);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<ReadMark>>> readMarks(String conversationId) async {
    try {
      final rows = await _client.rpc(
        'read_marks',
        params: {'conversation': conversationId},
      ) as List<dynamic>;
      return Ok([
        for (final r in rows.cast<Map<String, dynamic>>())
          ReadMark(
            userId: r['user_id'] as String,
            shares: r['shares'] as bool,
            readAt: switch (r['read_at']) {
              final String at => DateTime.parse(at),
              _ => null,
            },
            deliveredAt: switch (r['delivered_at']) {
              final String at => DateTime.parse(at),
              _ => null,
            },
          ),
      ]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Stream<ReadMark>>> readUpdates(String conversationId) async {
    // Sent by the database when a member who shares read status reads;
    // clients cannot send on this topic.
    final channel = _client.channel(
      'reads:$conversationId',
      opts: const RealtimeChannelConfig(private: true),
    );
    final reads = StreamController<ReadMark>();
    channel.onBroadcast(
      event: 'read',
      callback: (payload) {
        // Sent by the database (realtime.send), so the fields sit inside the
        // envelope's `payload`, unlike a client broadcast such as typing.
        final body = payload['payload'];
        if (body is! Map) return;
        final who = body['user_id'];
        final at = body['read_at'];
        if (who is String && at is String && !reads.isClosed) {
          reads.add(
            ReadMark(userId: who, shares: true, readAt: DateTime.parse(at)),
          );
        }
      },
    );
    reads.onCancel = () => leaveChannel(_client, channel);
    try {
      await joinChannel(channel);
    } catch (e) {
      leaveChannel(_client, channel, reads);
      return Err(_asFailure(e));
    }
    return Ok(reads.stream);
  }

  @override
  Future<Result<void>> markDelivered(
    String conversationId, {
    DateTime? upTo,
  }) async {
    try {
      await _client.rpc(
        'mark_delivered',
        params: {
          'conversation': conversationId,
          'up_to': upTo?.toUtc().toIso8601String(),
        },
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Stream<ReadMark>>> deliveredUpdates(
    String conversationId,
  ) async {
    // Sent by the database when any member's device receives messages; not
    // gated on read sharing; clients cannot send on this topic.
    final channel = _client.channel(
      'delivered:$conversationId',
      opts: const RealtimeChannelConfig(private: true),
    );
    final deliveries = StreamController<ReadMark>();
    channel.onBroadcast(
      event: 'delivered',
      callback: (payload) {
        // Sent by the database (realtime.send), so the fields sit inside the
        // envelope's `payload`, unlike a client broadcast such as typing.
        final body = payload['payload'];
        if (body is! Map) return;
        final who = body['user_id'];
        final at = body['delivered_at'];
        if (who is String && at is String && !deliveries.isClosed) {
          deliveries.add(
            ReadMark(
              userId: who,
              shares: false,
              deliveredAt: DateTime.parse(at),
            ),
          );
        }
      },
    );
    deliveries.onCancel = () => leaveChannel(_client, channel);
    try {
      await joinChannel(channel);
    } catch (e) {
      leaveChannel(_client, channel, deliveries);
      return Err(_asFailure(e));
    }
    return Ok(deliveries.stream);
  }

  @override
  Future<Result<void>> forward(
    Message message,
    List<String> conversationIds,
  ) async {
    final me = _uid;
    if (me == null) return const Err(DeniedFailure());
    try {
      for (final target in conversationIds) {
        if (message.stickerId case final sticker?) {
          // A sticker is a message of its own kind: the server function copies nothing, it only checks the sender may read the sticker.
          await _client.rpc(
            'send_sticker',
            params: {
              'p_conversation': target,
              'p_id': randomMessageId(),
              'p_sticker': sticker,
              'p_forwarded': true,
            },
          );
          continue;
        }
        String? path;
        final source = message.attachmentPath;
        // The server cannot copy what only this phone can read (LockedSender.sendOpened does).
        if (source != null && AttachmentRef.parse(source).key != null) {
          return const Err(DeniedFailure());
        }
        if (source != null) {
          // Server-side copy into the target's folder: its members can read
          // it, and nothing is uploaded again.
          final ext = source.contains('.') ? source.split('.').last : 'jpg';
          path =
              '$target/${DateTime.now().microsecondsSinceEpoch}'
              '-${me.substring(0, 8)}.$ext';
          await _client.storage.from('attachments').copy(source, path);
          if (message.file?.isVideo ?? false) {
            // The video's thumbnail travels with it.
            await _client.storage
                .from('attachments')
                .copy('$source.t', '$path.t');
          } else if (message.file == null) {
            // A photo's small notification picture travels with it too; an old photo has none, which is fine.
            try {
              await _client.storage
                  .from('attachments')
                  .copy('$source.t', '$path.t');
            } catch (_) {}
            // The small picture too; an old photo has none.
            try {
              await _client.storage
                  .from('attachments')
                  .copy('$source.s', '$path.s');
            } catch (_) {}
          }
        }
        await _client.from('messages').insert({
          'conversation_id': target,
          'sender_id': me,
          'body': message.body,
          'attachment_path': ?path,
          if (message.attachmentPreview case final preview?)
            'attachment_preview': base64Encode(preview),
          'forwarded': true,
          'photo_group': ?message.photoGroup,
          if (message.file case final file?) ...{
            'attachment_name': file.name,
            'attachment_mime': file.mime,
            'attachment_size': file.size,
            'attachment_duration_ms': ?file.durationMs,
            'attachment_waveform': ?file.waveform,
            'voice_transcript': ?file.transcript,
          },
        });
      }
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> deleteForEveryone(Message message) async {
    try {
      // The server's sweeper removes the storage files; the phone's copies go by the store's erase note, which keeps a file another message uses.
      await _client.rpc('delete_message', params: {'message': message.id});
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> hideForMe(Message message) async {
    try {
      await _client.rpc('hide_message', params: {'message': message.id});
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Message>> editMessage(Message message, String body) async {
    try {
      final row = await _client.rpc(
        'edit_message',
        params: {'message': message.id, 'body': body.trim()},
      );
      final answered = row as Map<String, dynamic>;
      final foreign = foreignAnswer(message.conversationId, answered);
      if (foreign != null) return Err(foreign);
      return Ok((await _open([_toMessage(answered)])).first);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Uri>> attachmentUrl(String attachmentPath) async {
    // A link to a locked file shows nothing: it is opened on the phone (attachmentBytes).
    if (AttachmentRef.parse(attachmentPath).key != null) {
      return const Err(DeniedFailure());
    }
    try {
      final signed = await _client.storage
          .from('attachments')
          .createSignedUrl(attachmentPath, 3600);
      return Ok(Uri.parse(signed));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> search(
    String query, {
    String? conversationId,
  }) async {
    try {
      final rows = await _client.rpc(
        'search_messages',
        params: {'query': query, 'conversation': conversationId},
      ) as List<dynamic>;
      final all = rows.cast<Map<String, dynamic>>();
      final mine = conversationId == null
          ? all
          : rowsOfChat(conversationId, all);
      return Ok(await _open(mine.map(_toMessage).toList()));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> messagesAround(
    String conversationId,
    Message anchor,
  ) async {
    try {
      final anchorAt = anchor.createdAt.toUtc().toIso8601String();
      final before = await _client
          .from('messages')
          .select(_messageColumns)
          .eq('conversation_id', conversationId)
          .lte('created_at', anchorAt)
          .order('created_at', ascending: false)
          .limit(_aroundWindow + 1)
          .retriedOnce();
      final after = await _client
          .from('messages')
          .select(_messageColumns)
          .eq('conversation_id', conversationId)
          .gt('created_at', anchorAt)
          .order('created_at', ascending: true)
          .limit(_aroundWindow)
          .retriedOnce();
      // `before` comes back newest-first and includes the anchor itself
      // (>=); reversed, followed by `after` (strictly newer, ascending),
      // gives one oldest-first run centred on the anchor.
      return Ok(await _page(conversationId, [...before.reversed, ...after]));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    try {
      final at = cursor.updatedAt.toUtc().toIso8601String();
      final rows = await _client
          .from('messages')
          .select('$_pageColumns, updated_at')
          .or('updated_at.gt.$at,and(updated_at.eq.$at,id.gt.${cursor.id})')
          .order('updated_at', ascending: true)
          .order('id', ascending: true)
          .limit(limit)
          .retriedOnce();
      return Ok(
        ChangePage(
          await _open([for (final r in rows) _toMessage(r)], fresh: true),
          rows.isEmpty
              ? null
              : ChangeCursor(
                  DateTime.parse(rows.last['updated_at'] as String),
                  rows.last['id'] as String,
                ),
        ),
      );
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<ChangeCursor?>> newestChange() async {
    try {
      final rows = await _client
          .from('messages')
          .select('id, updated_at')
          .order('updated_at', ascending: false)
          .order('id', ascending: false)
          .limit(1)
          .retriedOnce();
      if (rows.isEmpty) {
        return Ok(null);
      }
      final row = rows[0];
      return Ok(
        ChangeCursor(
          DateTime.parse(row['updated_at'] as String),
          row['id'] as String,
        ),
      );
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<Message>>> messagesBefore(
    String conversationId,
    DateTime before, {
    int limit = 500,
  }) async {
    try {
      final rows = await _client
          .from('messages')
          .select(_pageColumns)
          .eq('conversation_id', conversationId)
          .lte('created_at', before.toUtc().toIso8601String())
          .order('created_at', ascending: false)
          .limit(limit)
          .retriedOnce();
      return Ok(await _page(conversationId, rows.reversed.toList()));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  Message _toMessage(Map<String, dynamic> row) => Message(
    id: row['id'] as String,
    conversationId: row['conversation_id'] as String,
    senderId: row['sender_id'] as String,
    body: row['body'] as String,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
    attachmentPath: row['attachment_path'] as String?,
    attachmentPreview: _preview(row['attachment_preview']),
    replyTo: row['reply_to'] as String?,
    linkPreview: LinkPreview.fromJson(row['link_preview']),
    adminMsg: row['admin_msg'] as Map<String, dynamic>?,
    ciphertext: row['ciphertext'] as String?,
    olmType: (row['olm_type'] as num?)?.toInt(),
    forwarded: row['forwarded'] as bool? ?? false,
    poll: row['poll'] as bool? ?? false,
    contact: row['contact'] as bool? ?? false,
    stickerId: row['sticker_id'] as String?,
    albumCard: row['sticker_album'] as bool? ?? false,
    albumId: row['sticker_album_id'] as String?,
    photoGroup: row['photo_group'] as String?,
    location: SharedLocation.fromRow(
      lat: (row['location_lat'] as num?)?.toDouble(),
      lng: (row['location_lng'] as num?)?.toDouble(),
      body: row['body'] as String,
    ),
    file: switch (row['attachment_name']) {
      final String name => AttachedFile(
        name: stripHiddenChars(name),
        mime: row['attachment_mime'] as String? ?? 'application/octet-stream',
        size: (row['attachment_size'] as num?)?.toInt() ?? 0,
        durationMs: (row['attachment_duration_ms'] as num?)?.toInt(),
        waveform: row['attachment_waveform'] as String?,
        transcript: row['voice_transcript'] as String?,
      ),
      _ => null,
    },
    editedAt: switch (row['edited_at']) {
      final String at => DateTime.parse(at).toLocal(),
      _ => null,
    },
    deletion: switch (row['deleted']) {
      'vanished' => MessageDeletion.vanished,
      'placeholder' => MessageDeletion.placeholder,
      _ => null,
    },
    deletedBy: row['deleted_by'] as String?,
    deletedByAdmin: row['deleted_by_admin'] == true,
  );

  /// A preview that does not decode is dropped, never thrown: one bad row
  /// must not make a whole conversation unreadable. A missing preview only
  /// means the receiver waits for the photo.
  static Uint8List? _preview(Object? value) {
    if (value is! String) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }
}

/// Without a cache every look downloads again -- the behaviour before v0.9.
final class _NoCache implements AttachmentCache {
  const _NoCache();

  @override
  Future<Uint8List?> read(String path) async => null;

  @override
  Future<void> write(String path, Uint8List bytes) async {}

  @override
  Future<void> remove(String path) async {}

  @override
  Future<void> clear() async {}
}

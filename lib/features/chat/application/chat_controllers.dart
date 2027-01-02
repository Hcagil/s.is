import 'dart:async';
import 'dart:developer';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../../core/platform_features.dart';
import '../../../core/startup_marks.dart';
import '../../auth/application/session_controller.dart';
import '../../auth/domain/member.dart';
import '../../auth/domain/session_state.dart';
import '../../autodownload/application/auto_download_controller.dart';
import '../../autodownload/domain/auto_download_settings.dart';
import '../../notifications/application/push_controller.dart';
import '../../profile/application/profile_controller.dart';
import '../domain/admin_chat_repository.dart';
import '../domain/attachment.dart';
import '../domain/attachment_ref.dart';
import '../domain/busy_aware_store.dart';
import '../domain/chat_archive_repository.dart';
import '../domain/chat_delete_repository.dart';
import '../domain/chat_list_snapshot_store.dart';
import '../domain/chat_mark_repository.dart';
import '../domain/chat_pin_repository.dart';
import '../domain/chat_repository.dart';
import '../domain/join_cancellable.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/conversation.dart';
import '../domain/contact_share_repository.dart';
import '../domain/contacts_repository.dart';
import '../domain/external_picker.dart';
import '../domain/file_attachment.dart';
import '../domain/file_repository.dart';
import '../domain/gallery.dart';
import '../domain/group_settings.dart';
import '../domain/group_settings_repository.dart';
import '../domain/geo.dart';
import '../domain/links.dart';
import '../domain/location_services.dart';
import '../domain/location_share_repository.dart';
import '../domain/message.dart';
import '../domain/message_envelope.dart';
import '../domain/message_store.dart';
import '../../notifications/domain/notification_inbox.dart' show isUuidShape;
import '../domain/pending_push_messages.dart';
import 'pending_push_messages_provider.dart';
import '../domain/push_inbox_store.dart';
import '../domain/vanished_store.dart';
import '../domain/phone_book.dart';
import '../domain/photo_crop_renderer.dart';
import '../domain/picture_cropper.dart';
import '../domain/poll.dart';
import '../domain/poll_repository.dart';
import '../domain/reaction.dart';
import '../domain/reaction_repository.dart';
import '../domain/read_mark_store.dart';
import '../domain/read_marks.dart';
import '../domain/send_queue_store.dart';
import '../domain/recent_sticker_store.dart';
import '../domain/shared_location.dart';
import '../domain/shared_contact.dart';
import '../domain/sticker.dart';
import '../domain/sticker_maker.dart';
import '../domain/sticker_repository.dart';
import '../domain/text_sharer.dart';
import '../domain/timeline.dart';
import '../domain/video.dart';
import '../domain/video_gallery.dart';
import '../domain/voice.dart';
import 'catch_up_mark.dart';
import 'chat_drafts.dart';
import 'group_locker.dart';
import 'locked_sender.dart';
import 'locked_votes.dart';
import 'message_notice_controller.dart';
import 'message_opener.dart';
import 'reaction_opener.dart';
import 'security_code_controller.dart';
import 'store_write.dart';
import 'text_locker.dart';

part 'open_conversation.dart';
part 'conversation_list_controller.dart';
part 'contacts_controller.dart';
part 'find_from_contacts_controller.dart';
part 'file_controllers.dart';
part 'video_controllers.dart';
part 'voice_capture_controller.dart';
part 'voice_player_controller.dart';
part 'location_controllers.dart';
part 'sticker_controllers.dart';
part 'messages_controller.dart';
part 'reply_edit_controllers.dart';
part 'read_marks_controller.dart';
part 'reactions_controller.dart';
part 'polls_controller.dart';
part 'phone_book_controller.dart';
part 'chat_search_controller.dart';
part 'chat_list_search_controller.dart';
part 'live_catch_up.dart';
part 'store_sync_controller.dart';

final chatRepositoryProvider = Provider<ChatRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// Ends the Realtime join of a conversation's channel that is still out (the screen closed first), when the chat repository can ([JoinCancellable]); a no-op for any other.
final cancelPendingJoinProvider = Provider<void Function(String)>((ref) {
  final repo = ref.watch(chatRepositoryProvider);
  return (id) {
    // A cast, not a promotion: the two types are unrelated interfaces.
    if (repo is JoinCancellable) (repo as JoinCancellable).cancelJoin(id);
  };
});

/// Fires each time a Realtime message channel re-joins after a dropped connection; main overrides it. Empty in tests.
final realtimeRejoinedProvider = Provider<Stream<void>>(
  (_) => const Stream<void>.empty(),
);
final reactionRepositoryProvider = Provider<ReactionRepository>(
  (_) => throw UnimplementedError('override in main'),
);
final pollRepositoryProvider = Provider<PollRepository>(
  (_) => throw UnimplementedError('override in main'),
);
final textSharerProvider = Provider<TextSharer>(
  (_) => throw UnimplementedError('override in main'),
);
final adminChatRepositoryProvider = Provider<AdminChatRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// Answers an admin chat confirmation card: true removes the tester, false cancels.
final adminAnswerProvider =
    Provider<Future<Result<void>> Function(String cardId, bool yes)>(
      (ref) => ref.watch(adminChatRepositoryProvider).answer,
    );
final groupSettingsRepositoryProvider = Provider<GroupSettingsRepository>(
  (_) => throw UnimplementedError('override in main'),
);
final chatArchiveRepositoryProvider = Provider<ChatArchiveRepository>(
  (_) => throw UnimplementedError('override in main'),
);

final chatPinRepositoryProvider = Provider<ChatPinRepository>(
  (_) => throw UnimplementedError('override in main'),
);

final chatMarkRepositoryProvider = Provider<ChatMarkRepository>(
  (_) => throw UnimplementedError('override in main'),
);

final chatDeleteRepositoryProvider = Provider<ChatDeleteRepository>(
  (_) => throw UnimplementedError('override in main'),
);
final linkOpenerProvider = Provider<LinkOpener>(
  (_) => throw UnimplementedError('override in main'),
);

/// A short-lived URL for one attachment, kept while something shows it.
/// Signed for an hour; a screen open longer re-asks by being rebuilt.
final attachmentUrlProvider = FutureProvider.autoDispose.family<Uri, String>((
  ref,
  path,
) async {
  // A signed URL is issued to one account; a new account asks again.
  ref.watch(currentUserIdProvider);
  return switch (await ref.read(chatRepositoryProvider).attachmentUrl(path)) {
    Ok(:final value) => value,
    Err(:final failure) => throw failure,
  };
}, retry: (_, _) => null);

/// The phone's own photo library, for the attachment sheet's grid.
final galleryProvider = Provider<Gallery>(
  (_) => throw UnimplementedError('override in main'),
);

/// The phone's own contacts, for the Send a contact picker.
final phoneBookProvider = Provider<PhoneBook>(
  (_) => throw UnimplementedError('override in main'),
);

/// Sends a contact as a message.
final contactShareRepositoryProvider = Provider<ContactShareRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// Picks photos through another app on the phone (Google Photos, the
/// maker's gallery, Files...), for the attachment sheet's "From an app"
/// entry.
final externalPickerProvider = Provider<ExternalPicker>(
  (_) => throw UnimplementedError('override in main'),
);

/// Crops a picture on the phone into the final square JPEG, for the crop
/// screen.
final pictureCropperProvider = Provider<PictureCropper>(
  (_) => throw UnimplementedError('override in main'),
);

/// Turns and cuts a photo for the free crop screen in the send preview.
final photoCropRendererProvider = Provider<PhotoCropRenderer>(
  (_) => throw UnimplementedError('override in main'),
);

/// Photos already on this phone. Cleared on sign-out.
final attachmentCacheProvider = Provider<AttachmentCache>(
  (_) => throw UnimplementedError('override in main'),
);

/// Runs [onEnd] on every settled answer that the session has ended --
/// signed out, or Denied (revoked or replaced on another device) -- with
/// `fireImmediately` so a cold start landing directly on either state is
/// caught too. Shared by [attachmentCacheOwnerProvider] and
/// [chatListSnapshotOwnerProvider], mirroring pushInboxOwnerProvider's reach.
/// A replaced phone ([Replaced]) ends the same way, except for owners that
/// pass `onReplaced: false`.
void _onSessionEnd(
  Ref ref,
  Future<void> Function() onEnd, {
  bool onReplaced = true,
}) {
  ref.listen(sessionControllerProvider, (_, next) {
    switch (next.value) {
      case SignedOut() || Denied():
        unawaited(onEnd());
      case Replaced() when onReplaced:
        unawaited(onEnd());
      case _:
    }
  }, fireImmediately: true);
}

/// Wipes the cache above as soon as the session is found to have ended --
/// signed out, or Denied (revoked or replaced on another device) -- so
/// nothing of a previous member's photos or pictures survives on this phone.
final attachmentCacheOwnerProvider = Provider<void>((ref) {
  _onSessionEnd(ref, () => ref.read(attachmentCacheProvider).clear());
});

/// Where the conversation list's last snapshot lives on the phone. The real
/// implementation is overridden in main.dart; data/ is the only layer
/// allowed to import path_provider.
final chatListSnapshotStoreProvider = Provider<ChatListSnapshotStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// Where read marks are kept on the phone (seen ticks offline). Overridden in
/// main.dart; unset in most tests, so callers must tolerate the throw.
final readMarkStoreProvider = Provider<ReadMarkStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// Erases the snapshot above as soon as the session is found to have ended,
/// mirroring [attachmentCacheOwnerProvider] exactly: same two states, same
/// fireImmediately, same reach (a cold start landing directly on SignedOut
/// or Denied included). A snapshot is per-owner-checked on read too (see
/// DriftChatListSnapshotStore.load), so this is defence in depth, not the
/// only guard. It also erases the message store (see [_eraseMessageStore]).
final chatListSnapshotOwnerProvider = Provider<void>((ref) {
  _onSessionEnd(ref, () async {
    // In this order and in ONE routine: the snapshot clear must be queued
    // before the message store clear, or it would re-create the file.
    await _clearSnapshot(ref);
    await _eraseMessageStore(ref);
  });
});

Future<void> _clearSnapshot(Ref ref) async {
  try {
    await ref.read(chatListSnapshotStoreProvider).clear();
  } catch (_) {
    // No snapshot store configured (most tests) or the clear failed: the
    // message store is erased all the same.
  }
}

/// The on-phone message database (encrypted). Overridden in main.dart with a
/// provider that watches [currentUserIdProvider], so each account gets its own
/// instance; data/ is the only layer allowed to import drift.
final messageStoreProvider = Provider<MessageStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// The message store, or null when none is configured (most tests, where the
/// provider is not overridden). Never throws.
MessageStore? phoneStoreOf(Ref ref) {
  try {
    return ref.read(messageStoreProvider);
  } catch (_) {
    return null;
  }
}

/// Lines a plain push saved while the app was closed (see
/// [PendingPushMessages]) for [ownerId], oldest first. Dropped: a line
/// without a sender id, the locked placeholder, and any id in [known]
/// (already a push row or a stored message), and any vanished (deleted for everyone) id. Never throws.
Future<List<Message>> _pendingLines(
  Ref ref,
  String ownerId,
  Set<String> known,
) async {
  try {
    final all = await ref
        .read(pendingPushMessagesProvider)
        .pendingPushMessages(ownerId);
    // A message deleted for everyone stays gone: its tombstone beats a saved line.
    final store = phoneStoreOf(ref);
    final vanished = <String>{
      if (store is VanishedStore)
        for (final c in {for (final m in all) m.conversationId})
          ...await (store as VanishedStore).vanishedIds(c),
    };
    return [
      for (final m in all)
        if (isUuidShape(m.senderId) &&
            isUuidShape(m.id) &&
            !isLockedPlaceholder(m.body) &&
            !known.contains(m.id) &&
            !vanished.contains(m.id))
          m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  } catch (_) {
    return const [];
  }
}

/// The push_inbox read side of the message store, or null (no store, or a store without it, such as a test fake). Never throws.
PushInboxStore? _pushInboxOf(Ref ref) {
  final store = phoneStoreOf(ref);
  return store is PushInboxStore ? store as PushInboxStore : null;
}

/// Takes a vanished [message] out of [store], leaving only its id and chat id behind (a store without tombstones, such as a test fake, just removes it), then refreshes the chat's vanished ids so an open screen updates its quotes.
Future<void> _removeVanished(
  Ref ref,
  MessageStore store,
  Message message,
) async {
  if (store is VanishedStore) {
    await (store as VanishedStore).markVanished(
      message.id,
      message.conversationId,
    );
    if (ref.mounted) {
      ref.invalidate(vanishedIdsProvider(message.conversationId));
    }
  } else {
    await store.remove(message.id);
  }
}

/// [_removeVanished] for every row of [gone] and an upsert of [keep]; a store that can does both in one step. Returns the ids of [keep] written.
Future<Set<String>> _writePage(
  Ref ref,
  MessageStore store,
  List<Message> gone,
  List<Message> keep,
  DeleteStamp? askedAt,
) async {
  if (store is VanishedPageStore) {
    final written = await (store as VanishedPageStore).writePage(
      gone,
      keep,
      askedAt: askedAt,
    );
    if (ref.mounted) {
      for (final c in gone.map((m) => m.conversationId).toSet()) {
        ref.invalidate(vanishedIdsProvider(c));
      }
    }
    return written;
  }
  for (final m in gone) {
    await _removeVanished(ref, store, m);
  }
  if (keep.isEmpty) return const {};
  return store.upsertAll(keep, askedAt: askedAt);
}

/// Ids of the vanished messages of a chat, for a reply quote that points at one. Empty when no store is configured or it keeps no tombstones.
final vanishedIdsProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, conversationId) async {
      final store = phoneStoreOf(ref);
      return store is VanishedStore
          ? (store as VanishedStore).vanishedIds(conversationId)
          : const <String>{};
    });

/// Erases the database file and drops the store instance: after clear() an
/// upsert on the old instance would re-create rows under the old owner, so the
/// provider is invalidated and the next read builds a fresh store.
Future<void> _eraseMessageStore(Ref ref) async {
  final store = phoneStoreOf(ref);
  if (store == null) return;
  await store.clear();
  // Again, after the store closed and before a fresh one is built: a list
  // save that finished before store.clear() may have re-written the feed.
  await _clearSnapshot(ref);
  if (ref.mounted) ref.invalidate(messageStoreProvider);
}

/// One attachment's bytes: from this phone when they are here, otherwise
/// downloaded once and kept. Replaces a signed URL per look, which fetched
/// the whole photo again every time.
final attachmentBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, path) async {
      // Per account, like every other read.
      ref.watch(currentUserIdProvider);
      return switch (await ref
          .read(chatRepositoryProvider)
          .attachmentBytes(path)) {
        Ok(:final value) => value,
        Err(:final failure) => throw failure,
      };
    }, retry: (_, _) => null);

/// The small copy `<path>.s` for bubbles and grids; falls back to the full
/// file when none exists.
final attachmentThumbProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, path) async {
      // Per account, like every other read.
      ref.watch(currentUserIdProvider);
      return switch (await ref
          .read(chatRepositoryProvider)
          .attachmentThumbBytes(path)) {
        Ok(:final value) when value != null => value,
        Ok() => await ref.watch(attachmentBytesProvider(path).future),
        Err(:final failure) => throw failure,
      };
    }, retry: (_, _) => null);

/// One profile's or group's picture: from this phone when it is here,
/// otherwise downloaded once and kept. A changed picture is a new storage
/// path (never an overwrite), so this is never stale.
final avatarBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, path) async {
      ref.watch(currentUserIdProvider);
      return switch (await ref.read(chatRepositoryProvider).avatarBytes(path)) {
        Ok(:final value) => value,
        Err(:final failure) => throw failure,
      };
    }, retry: (_, _) => null);

/// Riverpod 3 retries a failed build automatically, which leaves the provider
/// loading-with-an-error indefinitely instead of settling on [AsyncError] — an
/// endless spinner where ARCHITECTURE requires a reason on screen. Worse, a
/// DeniedFailure is a refusal that no amount of retrying can turn into data.
/// Retries are off; [refresh] is the explicit way back.
Duration? _never(int retryCount, Object error) => null;

Future<T> _value<T>(Future<Result<T>> call) async => switch (await call) {
  Ok(:final value) => value,
  Err(:final failure) => throw failure,
};

/// Who is in a conversation, for its group page.
final conversationMembersProvider = FutureProvider.autoDispose
    .family<List<Member>, String>((ref, id) {
      // Per account: what a member may read depends on who "you" are.
      ref.watch(currentUserIdProvider);
      return _value(ref.read(chatRepositoryProvider).conversationMembers(id));
    }, retry: _never);

/// A conversation's photos, newest first.
final sharedMediaProvider = FutureProvider.autoDispose
    .family<List<Message>, String>((ref, id) {
      ref.watch(currentUserIdProvider);
      return _value(ref.read(chatRepositoryProvider).sharedMedia(id));
    }, retry: _never);

/// A conversation's links, newest first.
final sharedLinksProvider = FutureProvider.autoDispose
    .family<List<SharedLink>, String>((ref, id) async {
      ref.watch(currentUserIdProvider);
      // The server cannot search a locked text for a link: those come from this phone.
      final store = phoneStoreOf(ref);
      final local = <Message>[
        if (store != null)
          for (final mark in ['http', 'www'])
            ...await store.search(mark, conversationId: id, limit: 500),
      ];
      if (!ref.mounted) return const [];
      final asked = await ref.read(chatRepositoryProvider).sharedLinks(id);
      final byId = {
        for (final m in local) m.id: m,
        if (asked case Ok(:final value))
          for (final m in value) m.id: m,
      };
      if (asked case Err(:final failure) when byId.isEmpty) throw failure;
      return sharedLinksIn(
        byId.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
    }, retry: _never);

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../domain/conversation.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/message.dart';
import 'chat_controllers.dart';
import 'group_controller.dart';

/// The pinned message the bar shows: read from the already loaded messages
/// first (instant), else fetched once. Any error means no bar.
final pinnedMessageProvider = FutureProvider.autoDispose
    .family<Message?, String>((ref, conversationId) async {
      ref.watch(currentUserIdProvider);
      final id = ref.watch(
        conversationListProvider.select(
          (s) => (s.value ?? const <Conversation>[])
              .where((c) => c.id == conversationId)
              .firstOrNull
              ?.pinnedMessageId,
        ),
      );
      if (id == null) return null;
      final loaded = ref.read(messagesProvider).value ?? const <Message>[];
      final here = loaded.where((m) => m.id == id).firstOrNull;
      if (here != null) return here.isDeleted ? null : here;
      final r = await ref
          .read(chatPinRepositoryProvider)
          .pinnedMessage(conversationId, id);
      final found = switch (r) {
        Ok(:final value) => value,
        Err() => null,
      };
      if (found == null || !isLockedPlaceholder(found.body)) return found;
      // The server holds a locked message only: its words are on this phone.
      try {
        final near = await ref
            .read(messageStoreProvider)
            .around(conversationId, id, each: 0);
        final own = near.where((m) => m.id == id).firstOrNull;
        return own == null || own.isDeleted ? found : own;
      } catch (_) {
        return found;
      }
    });

/// Whether the signed-in member may pin a message here: never in the SIS
/// system chat or a conversation they left; always in a 1:1; in a group when
/// "all members may pin" is on or they are a current admin.
final canPinProvider = Provider.autoDispose.family<bool, String>((
  ref,
  conversationId,
) {
  final me = ref.watch(currentUserIdProvider);
  final c = ref
      .watch(conversationListProvider)
      .value
      ?.where((c) => c.id == conversationId)
      .firstOrNull;
  if (me == null || c == null || c.isSystem || c.hasLeft) return false;
  if (!c.isGroup || c.settings.membersCanPin) return true;
  final roster = ref.watch(groupRosterProvider(conversationId)).value;
  return roster?.any((m) => m.member.userId == me && !m.hasLeft && m.isAdmin) ??
      false;
});

final pinControllerProvider = Provider<PinController>(PinController.new);

/// Pinning a message and the "who may pin" switch. Each change shows at
/// once and goes back if the server refuses.
class PinController {
  PinController(this.ref);

  final Ref ref;

  /// Makes [message] its conversation's pinned message (replacing any
  /// earlier one). On success the "X pinned a message" line is re-read.
  Future<Result<void>> pinMessage(Message message) async {
    final account = ref.read(currentUserIdProvider);
    final id = message.conversationId;
    final list = ref.read(conversationListProvider.notifier);
    final before = list.pinnedMessageOf(id);
    list.applyPinnedMessage(id, message.id, account: account);
    final result = await ref
        .read(chatPinRepositoryProvider)
        .setPinnedMessage(id, message.id);
    if (!ref.mounted) return result;
    if (result is Err) {
      list.applyPinnedMessage(id, before, account: account);
    } else {
      ref.invalidate(pinEventsProvider(id));
    }
    return result;
  }

  /// Clears [conversationId]'s pinned message. Leaves no line in the chat.
  Future<Result<void>> unpinMessage(String conversationId) async {
    final account = ref.read(currentUserIdProvider);
    final list = ref.read(conversationListProvider.notifier);
    final before = list.pinnedMessageOf(conversationId);
    list.applyPinnedMessage(conversationId, null, account: account);
    final result = await ref
        .read(chatPinRepositoryProvider)
        .setPinnedMessage(conversationId, null);
    if (result is Err && ref.mounted) {
      list.applyPinnedMessage(conversationId, before, account: account);
    }
    return result;
  }

  /// Sets who may pin messages in a group: everyone ([allowed]) or admins
  /// only. Admin-only on the server.
  Future<Result<void>> setMembersCanPin(
    String conversationId,
    bool allowed,
  ) async {
    final account = ref.read(currentUserIdProvider);
    final list = ref.read(conversationListProvider.notifier);
    final before = list.settingsOf(conversationId);
    if (before == null) return const Err(DeniedFailure());
    list.applySettings(
      conversationId,
      before.copyWith(membersCanPin: allowed),
      account: account,
    );
    final result = await ref
        .read(chatPinRepositoryProvider)
        .setMembersCanPin(conversationId, allowed);
    if (result is Err && ref.mounted) {
      list.applySettings(
        conversationId,
        (list.settingsOf(conversationId) ?? before).copyWith(
          membersCanPin: before.membersCanPin,
        ),
        account: account,
      );
    }
    return result;
  }
}

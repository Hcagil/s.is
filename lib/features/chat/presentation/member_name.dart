import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../application/staff_registry_controller.dart';
import '../domain/conversation.dart';

/// A member's name for display. The data layer returns an empty name when a
/// profile is unknown; this is where it becomes the localised "Member".
String nameOrMember(AppLocalizations l, String name) =>
    name.isEmpty ? l.commonMember : name;

/// The one place that says what a chat is called (initials follow from it): a
/// staff chat is named by the server, until it answers by a neutral name.
/// [listen] is false in callbacks.
String chatName(
  WidgetRef ref,
  AppLocalizations l,
  Conversation c, {
  bool listen = true,
}) {
  if (c.staffKey != null) {
    final staff = listen
        ? ref.watch(staffRegistryProvider)
        : ref.read(staffRegistryProvider);
    final name = staff.titleFor(c.staffKey, l.localeName);
    if (name != null) return name;
  }
  return conversationLabel(l, c);
}

/// A chat's name without the server's staff names; screens use [chatName]. An
/// unknown 1:1 partner shows "Member".
String conversationLabel(AppLocalizations l, Conversation c) =>
    c.staffKey != null || c.isAdminChat
    ? l.staffChatTitleFallback
    : nameOrMember(l, c.label);

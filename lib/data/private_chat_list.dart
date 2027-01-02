import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

/// The chats that are private on this phone, ids only, read by the native notification code.
const privateChatsKey = 'sis.private_chats';

const _channel = MethodChannel('sis/notifications');

/// Written by the notification code into a list it created itself: not a chat id.
const _incomplete = '*';

/// Never throws: the list must not stop a sign-out or a store open.
Future<void> _run(Future<void> Function() job) async {
  try {
    await job();
  } catch (_) {}
}

/// The list only grows, so a chat the notification code added itself is never dropped.
Future<void> addPrivateChats(Iterable<String> ids) {
  final added = ids.toList();
  return _run(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    var old = <String>[];
    try {
      old = (jsonDecode(prefs.getString(privateChatsKey) ?? '[]') as List)
          .cast<String>()
          .toList();
    } catch (_) {}
    await prefs.setString(
      privateChatsKey,
      // The app's list is the full one: the notification code's "incomplete" mark goes.
      jsonEncode((<String>{...old, ...added}..remove(_incomplete)).toList()),
    );
    // The iPhone extension reads the app group, which shared_preferences cannot write.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _channel.invokeMethod<void>('addPrivateChats', added);
    }
  });
}

final _wiped = StreamController<String?>.broadcast();

/// Fires after a wipe with the next member, whose open store writes its marks again.
Stream<String?> get privateChatsWiped => _wiped.stream;

/// On iPhone the notification code writes its own list (app group), so that one is asked; an error there is thrown and the caller must not send.
// shortcut: on Android a missing or unreadable list answers false (a wrong true would mark a group); the app rewrites it at store open.
Future<bool> isPrivateChatListed(String id) async {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    final json = await _channel.invokeMethod<String>('privateChats');
    if (json == null) return false;
    final list = (jsonDecode(json) as List).cast<String>().toList();
    return id != _incomplete && list.contains(id);
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return id != _incomplete &&
        (jsonDecode(prefs.getString(privateChatsKey) ?? '[]') as List).contains(
          id,
        );
  } catch (_) {
    return false;
  }
}

Future<void> wipePrivateChats([String? nextOwner]) => _run(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(privateChatsKey);
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    await _channel.invokeMethod<void>('wipePrivateChats');
  }
  _wiped.add(nextOwner);
});

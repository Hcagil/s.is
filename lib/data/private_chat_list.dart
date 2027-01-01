import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

/// The chats that are private on this phone, ids only, read by the native notification code.
const privateChatsKey = 'sis.private_chats';

const _channel = MethodChannel('sis/notifications');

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
      jsonEncode(<String>{...old, ...added}.toList()),
    );
    // The iPhone extension reads the app group, which shared_preferences cannot write.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _channel.invokeMethod<void>('addPrivateChats', added);
    }
  });
}

Future<void> wipePrivateChats() => _run(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(privateChatsKey);
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    await _channel.invokeMethod<void>('wipePrivateChats');
  }
});

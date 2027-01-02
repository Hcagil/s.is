import 'dart:async';
import 'dart:ui';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, visibleForTesting;

import '../domain/push.dart';
import '../domain/reaction_push.dart';
import 'background_delivery.dart';
import 'local_push_display.dart';
import 'push_receipt_log.dart';

// The Android receiver starts a second Flutter engine at this entry point (PeekRunner.kt); this export keeps its library in the release build, where only code reachable from main and marked vm:entry-point survives.
export 'push_peek_entry.dart' show peekMain, peekPictureMain;
export 'background_delivery.dart' show BackgroundDelivery;

/// Reports a chat push as delivered from the background isolate (the saved session, no sign-in).
@visibleForTesting
BackgroundDelivery backgroundDelivery = const SupabaseBackgroundDelivery();

/// The sender's tick becomes "delivered" when the push lands, not when SIS is opened. Only a chat push for the saved user; never throws.
Future<void> _reportDelivered(RemoteMessage message) async {
  try {
    final d = message.data;
    final id = d['conversation_id'], user = d['user_id'];
    if (id is! String || id.isEmpty || user is! String) return;
    if (d['kind'] == 'reaction') return;
    if (await backgroundDelivery.savedUserId() != user) return;
    await backgroundDelivery
        .markDelivered(id)
        .timeout(const Duration(seconds: 5));
  } catch (_) {}
}

/// A push while the app is in the background or closed. Pushes carry data
/// only (the chat, and the title and body the server worded for this
/// member's preview setting). On Android InstantPush.kt (started by
/// PushArrivalReceiver) draws them, grouped into one SIS notification with
/// the unlock-protected buttons; this handler only keeps the receipt.
/// Registered in main; runs in its own isolate, which has
/// no Supabase session: what happens to each push is kept as a receipt
/// (PushReceiptLog) and uploaded by the app on its next open.
///
/// Every push that reaches here ends in exactly one terminal receipt: shown,
/// `dropped:reason`, or error. `shown` means the native receiver drew the
/// push (its arrival note says so).
@pragma('vm:entry-point')
Future<void> onBackgroundPush(RemoteMessage message) async {
  try {
    // The plugins this isolate uses (shared preferences, notifications).
    DartPluginRegistrant.ensureInitialized();
  } catch (_) {}
  final raw = message.data['message_id'];
  final messageId = raw is String ? raw : null;
  // Timings for the receipt (where a late push was late): when FCM sent it,
  // when it reached the phone (PushArrivalReceiver.kt), and now, when the
  // Dart handler starts; all epoch milliseconds, never message content.
  final arrival = await PushReceiptLog.takeArrival(messageId);
  await PushReceiptLog.add(
    'received',
    messageId: messageId,
    note:
        'sent=${message.sentTime?.millisecondsSinceEpoch ?? '?'} '
        'dart=${DateTime.now().millisecondsSinceEpoch} '
        '${arrival ?? 'native=?'}',
  );
  try {
    // InstantPush.kt drew this push, if it did, before this handler ran.
    await PushReceiptLog.add(
      await _deliver(
        message,
        drawnNatively: arrival?.contains('fast=native') ?? false,
      ),
      messageId: messageId,
    );
  } catch (e) {
    // Never rethrown into the plugin, never swallowed unreported.
    await PushReceiptLog.add('error', messageId: messageId, error: e);
  }
  // After the terminal receipt: the network call never delays it.
  await _reportDelivered(message);
}

/// Judges the push (nothing is drawn here); returns its terminal stage, `shown` or `dropped:reason`.
Future<String> _deliver(
  RemoteMessage message, {
  bool drawnNatively = false,
}) async {
  // A notification block means Android already drew this one itself (an
  // older build, or this device's shows_itself was still false when it was
  // sent): showing it again here would duplicate it.
  if (message.notification != null) return 'dropped:has_notification';
  final d = message.data;
  final id = d['conversation_id'], title = d['title'], body = d['body'];
  if (id is! String || title is! String || body is! String) {
    return 'dropped:missing_fields';
  }
  final owner = await LocalPushDisplay.currentOwner();
  if (owner == null) return 'dropped:no_owner';
  final targetUser = d['user_id'];
  // Every push carries user_id; one without it (or not a String) is forged.
  if (targetUser is! String || targetUser != owner) {
    return 'dropped:owner_mismatch';
  }
  if (!await LocalPushDisplay.notificationsEnabled()) {
    return 'dropped:notifications_off';
  }
  return drawnNatively ? 'shown' : 'dropped:not_drawn';
}

/// The device side of push; thin on purpose (ARCHITECTURE rule 4), verified
/// on a device. While the app is open nothing is shown: the chat list already
/// says what is new.
final class FirebasePushSource implements PushSource {
  FirebasePushSource(this._messaging, {this.onForeground, this.onReaction}) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // While the app is open nothing is shown, as on Android: pin the system
      // alert off so an iPhone shows nothing on top of the app.
      unawaited(_messaging.setForegroundNotificationPresentationOptions());
    }
    // A tap on a notification Android drew itself (this device's
    // shows_itself was still false when the push arrived): the same path
    // LocalPushDisplay taps already use.
    FirebaseMessaging.onMessageOpenedApp.listen((m) {
      final id = _tapOf(m);
      if (id != null) _taps.add(id);
    });
    // A push that arrives while the app is open proves a message exists: the app fetches it at once instead of waiting for Realtime.
    FirebaseMessaging.onMessage.listen((m) {
      final id = _conversationOf(m);
      if (id != null) onForeground?.call(id);
      // A reaction also goes to the top card (a separate path from the message one).
      final reaction = parseReactionPush(m.data);
      if (reaction != null) onReaction?.call(reaction);
    });
  }

  final FirebaseMessaging _messaging;

  /// Told the conversation of each push received while the app is in the foreground.
  final void Function(String conversationId)? onForeground;

  /// Told each reaction push received while the app is in the foreground (ids already UUID-shaped).
  final void Function(ReactionPush push)? onReaction;

  static final _taps = StreamController<String>.broadcast();

  /// Given to LocalPushDisplay.init in main: a notification tapped while the
  /// app runs.
  static void tapped(String conversationId) => _taps.add(conversationId);

  @override
  Future<bool> requestPermission() async {
    final s = await _messaging.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<PushPermissionStatus> permissionStatus() async {
    final s = await _messaging.getNotificationSettings();
    return switch (s.authorizationStatus) {
      AuthorizationStatus.authorized => PushPermissionStatus.authorized,
      AuthorizationStatus.provisional => PushPermissionStatus.provisional,
      // deniedPermanently is not reported by iOS or Android in practice; read
      // the same as a plain denial, which the explainer can still act on.
      AuthorizationStatus.denied ||
      AuthorizationStatus.deniedPermanently => PushPermissionStatus.denied,
      AuthorizationStatus.notDetermined => PushPermissionStatus.notDetermined,
    };
  }

  @override
  Future<String?> token() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        // The APNs token arrives shortly after launch; getToken fails
        // without it. Waits up to ~10 s, then gives up: a token refresh
        // registers it later (PushRegistration listens to those).
        for (
          var i = 0;
          i < 20 && await _messaging.getAPNSToken() == null;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      return await _messaging.getToken();
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<String> get tokenRefreshes => _messaging.onTokenRefresh;

  @override
  Future<String?> launchConversation() async {
    final local = await LocalPushDisplay.launchConversation();
    if (local != null) return local;
    // Cold start via a notification Android drew itself.
    return _tapOf(await _messaging.getInitialMessage());
  }

  @override
  Stream<String> get openedConversations => _taps.stream;

  @override
  Future<void> clearConversation(String conversationId) =>
      LocalPushDisplay.clear(conversationId);

  @override
  Future<void> clearAll() => LocalPushDisplay.clearAll();

  @override
  Future<void> forUser(String? userId) => LocalPushDisplay.forUser(userId);

  /// What a tap opens: a private admin note (kind admin, no conversation) taps as "admin:" (HomeScreen opens Admin Panels), else the conversation.
  static String? _tapOf(RemoteMessage? m) =>
      m?.data['kind'] == 'admin' ? 'admin:' : _conversationOf(m);

  static String? _conversationOf(RemoteMessage? m) {
    final id = m?.data['conversation_id'];
    return id is String && id.isNotEmpty ? id : null;
  }
}

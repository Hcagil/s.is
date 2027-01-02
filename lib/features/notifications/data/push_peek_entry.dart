import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../chat/data/rust_chat_file_crypto.dart';
import '../../chat/data/store/store_key.dart';
import '../../chat/data/store/store_location.dart';
import '../../chat/domain/attachment_ref.dart';
import '../../crypto/data/olm_peek.dart';
import '../../crypto/data/pickle_key.dart';

/// Channel to the Android PeekRunner (PeekRunner.kt).
const peekChannel = MethodChannel('com.esd.sis/peek');

/// Channel to the Android PictureOpener (PictureOpener.kt).
const pictureChannel = MethodChannel('com.esd.sis/peek_picture');

final _uuidShape = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Entry of the headless engine started for one encrypted push: asks Kotlin
/// for the push fields ('take' returns a Map with String keys user_id,
/// conversation_id, message_id, ct and ot (ot is a String like "0"), plus
/// optional sk and si: a pre-key push's sender key and id (si also for a group
/// message), gk and gt: the key of a group message's session and its Olm type,
/// never logged, and
/// lang: 'tr' for a phone in Turkish), peeks,
/// and always answers 'done' with a Map {text, reason, name, older}: the text, or null
/// plus a fixed reason code (never text, ids or keys), the chat partner's
/// name from the phone's own copy of the chat (null when unknown), and older (message id -> text) read from the store for the optional comma-joined 'older' ids of 'take' (in memory only), and for a photo or video picture_key and picture_video: what opens its small picture (never logged, never stored by Kotlin). Never
/// throws. For kind 'reaction' (with reactor_id) it calls peekReaction instead and answers 'done' with emoji and quote (null text); that path writes nothing. It writes only through peekEncryptedText (see there): the opened text of a chat the phone already knows, into push_inbox, and only when 'take' carried budget_ms. 'done' is answered after that write has committed and its connection is closed.
@pragma('vm:entry-point')
Future<void> peekMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  String? text;
  String? reason;
  String? peerName;
  String? emoji;
  String? quote;
  Map<String, String> older = const {};
  ({String key, bool video})? picture;
  try {
    final a = await peekChannel.invokeMapMethod<String, String>('take');
    // Push time Kotlin still allows when it answered 'take' (ms); the text is saved into the store only when enough is left.
    final budget = int.tryParse(a?['budget_ms'] ?? '');
    final took = Stopwatch()..start();
    final key = await StoreKey().read();
    final pickle = await PickleKey().read();
    if (a == null) {
      reason = 'no_args';
    } else if (key == null) {
      reason = 'no_store_key';
    } else if (pickle == null) {
      reason = 'no_pickle_key';
    } else if (a['kind'] == 'reaction' &&
        !(_uuidShape.hasMatch(a['reactor_id'] ?? '') &&
            _uuidShape.hasMatch(a['message_id'] ?? ''))) {
      reason = 'bad_args';
    } else {
      if (a['kind'] == 'reaction') {
        final r = await peekReaction(
          storePath: (await storeFile()).path,
          storeKeyHex: key,
          pickleKey: pickle,
          ownerId: a['user_id']!,
          conversationId: a['conversation_id']!,
          messageId: a['message_id']!,
          reactorId: a['reactor_id']!,
          ciphertext: a['ct']!,
          olmType: int.parse(a['ot']!),
          onFail: (r) => reason = r,
          onPeerName: (n) => peerName = n,
        );
        emoji = r?.emoji;
        quote = r?.quote;
      } else {
        text = await peekEncryptedText(
          storePath: (await storeFile()).path,
          storeKeyHex: key,
          pickleKey: pickle,
          ownerId: a['user_id']!,
          conversationId: a['conversation_id']!,
          messageId: a['message_id']!,
          ciphertext: a['ct']!,
          olmType: int.parse(a['ot']!),
          senderKey: a['sk'],
          senderId: a['si'],
          groupKey: switch ((a['gk'], int.tryParse(a['gt'] ?? ''))) {
            (final key?, final type?) => (ciphertext: key, olmType: type),
            _ => null,
          },
          olderIds: (a['older'] ?? '')
              .split(',')
              .where((s) => s.isNotEmpty)
              .toList(),
          onFail: (r) => reason = r,
          onPeerName: (n) => peerName = n,
          onOlder: (o) => older = o,
          turkish: a['lang'] == 'tr',
          onPicture: (p) => picture = p,
          budgetLeftMs: budget == null
              ? null
              : () => budget - took.elapsedMilliseconds,
          // A fixed code, never text, ids or keys.
          onInbox: (c) => debugPrint('sis.peek inbox $c'),
        );
      }
    }
  } catch (e) {
    text = null;
    picture = null; // any failure leaves the notification locked
    reason = 'other:${e.runtimeType}';
  }
  if (text != null || emoji != null) {
    reason = null;
  } else {
    reason ??= 'decrypt_fail';
  }
  if (kDebugMode) {
    debugPrint('sis.peek done reason=$reason older=${older.length}');
  }
  await peekChannel.invokeMethod<void>('done', {
    'text': text,
    'emoji': emoji,
    'quote': quote,
    'reason': reason,
    'name': peerName,
    'older': older,
    'picture_key': picture?.key,
    'picture_video': picture?.video,
  });
}

/// Entry of the headless engine that opens the locked small pictures of photo and video notifications (PictureOpener.kt): 'take' gives the next one ({key, sealed}: its file key and the downloaded bytes) or null when none waits, 'done' takes {plain}: the opened picture, or null when it does not open. In memory only: nothing is written, nothing is logged.
@pragma('vm:entry-point')
Future<void> peekPictureMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  while (true) {
    final a = await pictureChannel.invokeMapMethod<String, Object?>('take');
    if (a == null) return; // Kotlin ends this engine now
    Uint8List? plain;
    try {
      plain = await const RustChatFileCrypto().open(
        AttachmentRef('.t', a['key']! as String),
        a['sealed']! as Uint8List,
      );
    } catch (_) {
      // The notification keeps its words and has no picture.
    }
    await pictureChannel.invokeMethod<void>('done', {'plain': plain});
  }
}

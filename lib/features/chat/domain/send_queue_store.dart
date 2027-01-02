import 'dart:convert';
import 'dart:typed_data';

import 'file_attachment.dart';
import 'shared_location.dart';
import 'video.dart';

/// A photo waiting to be sent: its bytes were copied into the app's own folder ([file], id = the message id, mime = the photo's content type, name = `photo.<extension>`), so it survives the app being killed.
final class QueuedPhoto {
  /// Creates a queued photo.
  const QueuedPhoto({required this.file, this.preview, this.group});

  /// The kept copy of the photo.
  final PickedFile file;

  /// The tiny blurred preview sent with the message, or null.
  final Uint8List? preview;

  /// The album id shared by photos picked together, or null for a lone photo.
  final String? group;
}

/// One queued send, as saved: a text, a photo, a file, a video not yet shrunk, or a place.
final class QueuedRecord {
  /// Creates a queued record with the given properties.
  const QueuedRecord({
    required this.id,
    required this.conversationId,
    required this.createdAt,
    this.body = '',
    this.replyTo,
    this.file,
    this.video,
    this.location,
    this.stickerId,
    this.albumId,
    this.albumName,
    this.photo,
    this.fileKey,
    this.fromBox = false,
  });

  /// Sent from the writing box just now: the save that first writes this row removes the unsent text equal to [body] in the same transaction. Not saved itself.
  final bool fromBox;

  /// The ID of the message that will be sent (also file.id / video.id).
  final String id;

  /// A photo to send (its caption is [body]), or null.
  final QueuedPhoto? photo;

  /// The conversation ID.
  final String conversationId;

  /// When this record was created.
  final DateTime createdAt;

  /// The typed text of a text send, '' otherwise.
  final String body;

  /// The ID of the message answered, or null.
  final String? replyTo;

  /// A file or an already shrunk video, or null.
  final PickedFile? file;

  /// A video still to be shrunk, or null.
  final VideoSource? video;

  /// A place to send, or null.
  final SharedLocation? location;

  /// A sticker to send, or null.
  final String? stickerId;

  /// An own album to share as a card (with its name in [albumName]), or null.
  final String? albumId;

  /// The key its file is locked with in a private chat, made before the first try: a retry finds the file it already stored.
  final String? fileKey;

  /// The shared album's name, shown on the pending card.
  final String? albumName;
}

/// Encodes a list of queued records into a JSON string.
String encodeQueue(List<QueuedRecord> records) {
  final List<Map<String, Object?>> json = [];
  for (final record in records) {
    final Map<String, Object?> map = {
      'id': record.id,
      'conversationId': record.conversationId,
      'createdAt': record.createdAt.millisecondsSinceEpoch,
      'body': record.body,
    };
    if (record.replyTo != null) {
      map['replyTo'] = record.replyTo!;
    }
    if (record.file != null) {
      final f = record.file!;
      final fileMap = <String, Object?>{
        'id': f.id,
        'path': f.path,
        'name': f.name,
        'mime': f.mime,
        'size': f.size,
      };
      if (f.durationMs != null) {
        fileMap['durationMs'] = f.durationMs!;
      }
      if (f.thumbPath != null) {
        fileMap['thumbPath'] = f.thumbPath!;
      }
      if (f.waveform != null) {
        fileMap['waveform'] = f.waveform!;
      }
      if (f.transcript != null) {
        fileMap['transcript'] = f.transcript!;
      }
      map['file'] = fileMap;
    } else if (record.video != null) {
      final v = record.video!;
      final videoMap = <String, Object?>{
        'id': v.id,
        'path': v.path,
        'name': v.name,
        'size': v.size,
        'durationMs': v.durationMs,
        'width': v.width,
        'height': v.height,
        'thumbPath': v.thumbPath,
      };
      map['video'] = videoMap;
    }
    final loc = record.location;
    if (loc != null) {
      map['location'] = <String, Object?>{
        'lat': loc.lat,
        'lng': loc.lng,
        'name': loc.name,
        'address': loc.address,
      };
    }
    if (record.stickerId != null) {
      map['stickerId'] = record.stickerId!;
    }
    final photo = record.photo;
    if (photo != null) {
      final f = photo.file;
      map['photo'] = <String, Object?>{
        'id': f.id,
        'path': f.path,
        'name': f.name,
        'mime': f.mime,
        'size': f.size,
        if (photo.preview != null) 'preview': base64Encode(photo.preview!),
        if (photo.group != null) 'group': photo.group!,
      };
    }
    if (record.albumId != null) {
      map['albumId'] = record.albumId!;
      map['albumName'] = record.albumName ?? '';
    }
    if (record.fileKey != null) map['fileKey'] = record.fileKey!;
    json.add(map);
  }
  return jsonEncode(json);
}

/// Decodes a JSON string into a list of queued records.
List<QueuedRecord> decodeQueue(String? json) {
  if (json == null || json.isEmpty) {
    return const [];
  }
  try {
    final List<dynamic> raw = jsonDecode(json) as List<dynamic>;
    final List<QueuedRecord> result = [];
    for (final item in raw) {
      try {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id'] as String;
        final conversationId = item['conversationId'] as String;
        final createdAt = DateTime.fromMillisecondsSinceEpoch(
          item['createdAt'] as int,
        );
        final body = item['body'] as String? ?? '';
        final replyTo = item['replyTo'] as String?;
        PickedFile? file;
        VideoSource? video;
        SharedLocation? location;
        if (item.containsKey('file')) {
          final f = item['file'] as Map<String, dynamic>;
          file = PickedFile(
            id: f['id'] as String,
            path: f['path'] as String,
            name: f['name'] as String,
            mime: f['mime'] as String,
            size: f['size'] as int,
            durationMs: f['durationMs'] as int?,
            thumbPath: f['thumbPath'] as String?,
            waveform: f['waveform'] as String?,
            transcript: f['transcript'] as String?,
          );
        } else if (item.containsKey('video')) {
          final v = item['video'] as Map<String, dynamic>;
          video = VideoSource(
            id: v['id'] as String,
            path: v['path'] as String,
            name: v['name'] as String,
            size: v['size'] as int,
            durationMs: v['durationMs'] as int,
            width: v['width'] as int,
            height: v['height'] as int,
            thumbPath: v['thumbPath'] as String,
          );
        }
        if (item.containsKey('location')) {
          final l = item['location'] as Map<String, dynamic>;
          location = SharedLocation(
            lat: (l['lat'] as num).toDouble(),
            lng: (l['lng'] as num).toDouble(),
            name: l['name'] as String,
            address: l['address'] as String? ?? '',
          );
        }
        QueuedPhoto? photo;
        if (item.containsKey('photo')) {
          final p = item['photo'] as Map<String, dynamic>;
          final preview = p['preview'] as String?;
          photo = QueuedPhoto(
            file: PickedFile(
              id: p['id'] as String,
              path: p['path'] as String,
              name: p['name'] as String,
              mime: p['mime'] as String,
              size: p['size'] as int,
            ),
            preview: preview == null ? null : base64Decode(preview),
            group: p['group'] as String?,
          );
        }
        result.add(
          QueuedRecord(
            id: id,
            conversationId: conversationId,
            createdAt: createdAt,
            body: body,
            replyTo: replyTo,
            file: file,
            video: video,
            location: location,
            stickerId: item['stickerId'] as String?,
            albumId: item['albumId'] as String?,
            albumName: item['albumName'] as String?,
            photo: photo,
            fileKey: item['fileKey'] as String?,
          ),
        );
      } catch (_) {
        // Skip invalid entries
        continue;
      }
    }
    return result;
  } catch (_) {
    return const [];
  }
}

/// Where the send queue is kept on the phone, per member.
abstract interface class SendQueueStore {
  /// The records saved for [userId], oldest first; those whose file or video is gone from the phone are left out. Throws when the store cannot be read: that is not "empty", and saving then would wipe what is there.
  Future<List<QueuedRecord>> load(String userId);

  /// Replaces what is saved for [userId]. Throws StoreWriteException (message_store.dart) when the write still fails after its retries; the queue in memory stays the live copy, so the caller saves again on its next change.
  Future<void> save(String userId, List<QueuedRecord> records);

  /// Forgets everything saved for every member (sign-out).
  Future<void> clear();
}

/// The ciphertext a queued send was locked into (base64) and its Olm type (0 pre-key, 1 normal).
final class QueuedCiphertext {
  /// Creates a queued ciphertext.
  const QueuedCiphertext(
    this.ciphertext,
    this.olmType, {
    this.lockedFor,
    this.earlier,
  });

  /// Base64 of the Olm message bytes.
  final String ciphertext;

  /// 0 pre-key, 1 normal, 2 a group's.
  final int olmType;

  /// The identity key of the one phone that opens it; null for a group, or when it was saved before this was kept.
  final String? lockedFor;

  /// The ciphertext this one took the place of: the server may hold that one already.
  final String? earlier;
}

/// The locked form of a queued text send, kept with its queue row so a retry sends the very same ciphertext.
abstract interface class QueuedCiphertexts {
  /// The ciphertext saved for the queued send [id] of [userId], or null when none (or unreadable). Throws when the read did not run.
  Future<QueuedCiphertext?> ciphertextOf(String userId, String id);
}

/// Rows of the saved queue whose file or video is gone from the phone.
abstract interface class QueuedLosses {
  /// Removes those rows of [userId] and returns their conversation ids, so each is said once.
  Future<Set<String>> takeLost(String userId);
}

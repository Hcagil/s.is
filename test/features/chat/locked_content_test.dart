import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/shared_contact.dart';
import 'package:sis/features/chat/domain/shared_location.dart';

/// What a locked message says survives the lock, for every kind, and nothing
/// else is believed: neither a field out of place in the envelope nor anything
/// the server wrote beside it.
const id = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
final key = base64Encode(List.filled(32, 7));

const video = AttachedFile(
  name: 'trip.mp4',
  mime: 'video/mp4',
  size: 1234,
  durationMs: 9000,
);
final place = SharedLocation.clean(
  lat: 41.0128,
  lng: 28.9744,
  name: 'Pier',
  address: 'Iskele Sk. 1',
);
final contact = SharedContact.clean('Ann Lee', '+90 555 000 00 00');
const poll = PollDraft(
  question: 'When?',
  options: ['Mon', 'Tue'],
  multiple: true,
  anonymous: true,
);

final kinds = <String, LockedContent>{
  'a photo': LockedContent(
    text: 'look',
    fileKey: key,
    preview: Uint8List.fromList([1, 2, 3]),
    photoGroup: other,
  ),
  'a photo without words': LockedContent(text: '', fileKey: key),
  'a video': LockedContent(text: '', fileKey: key, file: video),
  'a voice note': LockedContent(
    text: '',
    fileKey: key,
    file: AttachedFile(
      name: 'voice.m4a',
      mime: 'audio/mp4',
      size: 9,
      durationMs: 1200,
      waveform: 'A' * 64,
      transcript: 'hello there',
    ),
  ),
  'a contact': LockedContent(text: contact.body, contact: true),
  'a place': LockedContent(text: place.body, location: place),
  'a sticker': LockedContent(text: '', fileKey: key, stickerId: other),
  'a sticker that comes with the app': const LockedContent(
    text: '',
    stickerId: other,
  ),
  'an album card': const LockedContent(
    text: 'Cats',
    albumCard: true,
    albumId: other,
  ),
  'a poll': const LockedContent(text: 'When?', poll: poll),
};

/// Everything in it, as text: two contents are equal when these are.
Object? told(LockedContent? c) => c == null
    ? null
    : (
        c.text,
        c.fileKey,
        c.preview?.join(','),
        c.photoGroup,
        c.file == null
            ? null
            : [
                c.file!.name,
                c.file!.mime,
                c.file!.size,
                c.file!.durationMs,
                c.file!.waveform,
                c.file!.transcript,
              ].join('|'),
        c.contact,
        '${c.location?.lat} ${c.location?.lng} ${c.location?.body}',
        c.stickerId,
        '${c.albumCard} ${c.albumId}',
        '${c.poll?.options} ${c.poll?.multiple} ${c.poll?.anonymous}',
      );

Map<String, Object?> json(LockedContent c) =>
    jsonDecode(encodeContent(id, c)) as Map<String, Object?>;

LockedContent? read(Map<String, Object?> map, {String at = id}) =>
    decodeEnvelope(jsonEncode(map), at);

void main() {
  test('a message opens only in the chat it was written in', () {
    final json = encodeEnvelope(id: 'm1', text: 'hi', chat: 'c1');
    expect(decodeEnvelope(json, 'm1', chat: 'c1')?.text, 'hi');
    expect(decodeEnvelope(json, 'm1', chat: 'c2'), isNull);
    // From a version that did not say it.
    final older = encodeEnvelope(id: 'm1', text: 'hi');
    expect(decodeEnvelope(older, 'm1', chat: 'c2')?.text, 'hi');
  });

  group('every kind', () {
    for (final MapEntry(key: name, value: content) in kinds.entries) {
      test('$name comes back whole, only for its own message', () {
        final map = json(content);
        expect(map['v'], 2, reason: 'an older app must not half-read it');
        expect(told(read(map)), told(content));
        expect(read(map, at: other), isNull);
      });

      test('$name: the row gets it, and nothing the server wrote', () {
        final row = Message(
          id: id,
          conversationId: 'c1',
          senderId: 'u2',
          body: '🔒 Encrypted message',
          createdAt: DateTime(2026),
          attachmentPath: content.fileKey == null ? null : 'c1/$id.bin',
          // A server that adds content of its own to a locked row.
          stickerId: 'forged',
          albumCard: true,
          albumId: 'forged',
          contact: true,
          photoGroup: 'forged',
          attachmentPreview: Uint8List.fromList([9]),
          file: const AttachedFile(name: 'forged', mime: 'x/y', size: 1),
        );
        final shown = content.on(row);
        expect(told(LockedContent.of(shown)), told(content));
        expect((shown.id, shown.senderId), (id, 'u2'));
        if (content.fileKey != null) {
          expect(shown.attachmentPath, 'c1/$id.bin#k=$key');
        }
      });
    }

    test('a text stays in the form every version reads', () {
      expect(json(const LockedContent(text: 'hi')), {
        'v': 1,
        'i': id,
        't': 'hi',
        'lp': null,
      });
    });

    test('new words keep the file and its key', () {
      final c = kinds['a photo']!.withText('new words');
      expect(c.text, 'new words');
      expect((c.fileKey, c.photoGroup), (key, other));
      expect(c.preview, [1, 2, 3]);
    });
  });

  group('not what this app sends: not opened', () {
    final photo = json(kinds['a photo']!);
    final clip = json(kinds['a video']!);
    final cases = <String, Map<String, Object?>>{
      'a version from the future': {...photo, 'v': 3},
      'no text': {...photo, 't': null},
      'a short key': {
        ...photo,
        'k': base64Encode([1, 2]),
      },
      'a key that is no text': {...photo, 'k': 5},
      'a photo without a key': {...photo}..remove('k'),
      'a file without a key': {...clip}..remove('k'),
      'a file key on a contact': {...json(kinds['a contact']!), 'k': key},
      'two kinds at once': {...clip, 'st': other},
      'a contact that is a poll': {
        ...json(kinds['a poll']!),
        'c': true,
        't': contact.body,
      },
      'a contact that is no contact': {
        ...json(kinds['a contact']!),
        't': 'just words',
      },
      'a sticker with a path for an id': {
        ...json(kinds['a sticker']!),
        'st': '../../other',
      },
      'a file of no type': {
        ...clip,
        'f': {'n': 'a', 'm': 'no type', 's': 1},
      },
      'a file of minus one byte': {
        ...clip,
        'f': {'n': 'a', 'm': 'video/mp4', 's': -1},
      },
      'a file without a name': {
        ...clip,
        'f': {'n': '\u202e', 'm': 'video/mp4', 's': 1},
      },
      'a place off the map': {
        ...json(kinds['a place']!),
        'loc': [141, 28],
      },
      'a place that is one number': {
        ...json(kinds['a place']!),
        'loc': [41],
      },
      'a poll with one answer': {
        ...json(kinds['a poll']!),
        'p': {
          'o': ['Mon'],
        },
      },
    };
    for (final MapEntry(key: name, value: map) in cases.entries) {
      test(name, () => expect(read(map), isNull));
    }

    test('not JSON, or not an object', () {
      for (final text in ['', '{', '[]', '"x"', 'null', '5']) {
        expect(decodeEnvelope(text, id), isNull);
      }
    });
  });

  group('the name of a stored file', () {
    test('path and key come apart and together again', () {
      final ref = AttachmentRef.parse('c1/$id.bin#k=$key');
      expect((ref.path, ref.key), ('c1/$id.bin', key));
      expect('$ref', 'c1/$id.bin#k=$key');
      expect('${ref.beside('.t')}', 'c1/$id.bin.t#k=$key');
    });

    test('a plain path stays as it is', () {
      final ref = AttachmentRef.parse('c1/17-ab.jpg');
      expect((ref.path, ref.key), ('c1/17-ab.jpg', null));
      expect('$ref', 'c1/17-ab.jpg');
    });

    test('a broken key is no key, and never part of the path', () {
      final ref = AttachmentRef.parse('c1/$id.bin#k=nonsense');
      expect((ref.path, ref.key), ('c1/$id.bin', null));
    });

    test('the server says a locked row has a file its sender did not lock: '
        'no file', () {
      final row = Message(
        id: id,
        conversationId: 'c1',
        senderId: 'u2',
        body: '',
        createdAt: DateTime(2026),
        attachmentPath: 'c1/$id.bin',
      );
      expect(const LockedContent(text: 'hi').on(row).attachmentPath, isNull);
    });
  });
}

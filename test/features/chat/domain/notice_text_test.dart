// What a notification says and shows for an opened message, on the vectors
// the iPhone's Rust side is tested with too (rust/src/notice_tests.rs): the
// same words for the same content on both phones, in both languages.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/notice_text.dart';
import 'package:sis/l10n/app_localizations.dart';

void main() {
  const id = '33333333-3333-4333-8333-333333333333';
  final en = lookupAppLocalizations(const Locale('en'));
  final tr = lookupAppLocalizations(const Locale('tr'));
  final row = Message(
    id: id,
    conversationId: 'c1',
    senderId: 'alice',
    body: '',
    createdAt: DateTime.utc(2026),
  );
  final vectors = (jsonDecode(
    File('test/fixtures/locked_notice_vectors.json').readAsStringSync(),
  ) as List).cast<Map<String, dynamic>>();

  for (final v in vectors) {
    test('${v['name']}', () {
      final envelope = v['envelope'] as Map<String, dynamic>;
      final m = decodeEnvelope(jsonEncode(envelope), id)!.onOwnPath(row);
      expect(noticeText(m, en), v['en']);
      expect(noticeText(m, tr), v['tr']);
      final picture = noticePicture(m);
      expect(
        picture == null ? null : (picture.video ? 'video' : 'photo'),
        v['picture'],
      );
      if (picture != null) expect(picture.key, envelope['k']);
    });
  }

  test('a photo that is not locked has no key to open', () {
    expect(noticePicture(row.withAttachment('c1/a.jpg')), isNull);
  });
}

// The seam to Kotlin's PictureOpener: peekPictureMain takes locked small
// pictures ('take' {key, sealed}) until there is none left and answers each
// with 'done' {plain}: the opened picture, or null when it does not open.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/rust_chat_file_crypto.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/notifications/data/push_peek_entry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = base64Encode(List.generate(32, (i) => i + 1));
  final other = base64Encode(List.generate(32, (i) => i + 2));
  final picture = Uint8List.fromList(List.generate(20000, (i) => i % 251));

  Future<List<Object?>> run(List<Map<String, Object?>> waiting) async {
    final done = <Object?>[];
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(pictureChannel, (c) async {
      if (c.method == 'take') {
        return waiting.isEmpty ? null : waiting.removeAt(0);
      }
      done.add((c.arguments as Map)['plain']);
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(pictureChannel, null));
    await peekPictureMain();
    return done;
  }

  Future<Uint8List> lock(String path) =>
      const RustChatFileCrypto().lock(AttachmentRef(path, key), picture);

  test('each waiting picture is opened with its key, a bad one is null and '
      'does not stop the next', () async {
    final notice = await lock('c1/a.bin.t');
    final main = await lock('c1/a.bin');
    final done = await run([
      {'key': key, 'sealed': notice},
      {'key': other, 'sealed': notice},
      {'key': 'not a key', 'sealed': notice},
      // The full photo is locked under another label: it is no small picture.
      {'key': key, 'sealed': main},
      {'key': key, 'sealed': Uint8List(0)},
      {'key': key, 'sealed': notice},
    ]);
    expect(done, [picture, null, null, null, null, picture]);
  });

  test('with nothing waiting it ends at once', () async {
    expect(await run([]), isEmpty);
  });
}

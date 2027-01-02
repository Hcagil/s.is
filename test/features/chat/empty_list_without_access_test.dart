@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';

import '../../support/fakes.dart' show CheckingAuth;

late Directory app;

Message msg(
  String id,
  String senderId,
  DateTime at, {
  String? path,
  LinkPreview? card,
}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: senderId,
  body: card == null ? '' : 'link',
  createdAt: at,
  attachmentPath: path,
  linkPreview: card,
);

Future<(Phone, Directory, String, FileAttachmentCache)> boot({
  String senderId = 'u2',
  Duration age = Duration.zero,
  AttachmentCache Function(AttachmentCache)? cacheWrap,
  required NoAccess auth,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final cacheDir = Directory('${app.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(h.dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(
      cacheWrap == null ? cache : cacheWrap(cache),
    ),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    authRepositoryProvider.overrideWithValue(auth),
    draftStoreProvider.overrideWith(
      (ref) =>
          DriftDraftStore(ref.watch(messageStoreProvider) as DriftMessageStore),
    ),
  ]);
  addTearDown(() => quit(p.c));

  final at = DateTime.now().subtract(age);
  p.chat.history['c1'] = [
    ...rows('zebrafish', 120),
    msg('ph', senderId, at, path: 'c1/only.png'),
    msg(
      'cd',
      senderId,
      at,
      card: LinkPreview(
        url: Uri.parse('https://example.test'),
        title: 'T',
        description: null,
        site: null,
        imagePath: 'c1/card.jpg',
      ),
    ),
    fileMessage('doc1', senderId: senderId, createdAt: at),
    msg('keep', senderId, at, path: 'c1/keep.png'),
    msg('sa', senderId, at, path: 'x/shared.png'),
    msg('sb', senderId, at, path: 'x/shared.png'),
  ];
  await p.openC1();
  await until('rows stored', () async {
    final ids = await p.store.messageIds('c1');
    return ids.contains('sb') && ids.contains('ph');
  });

  for (final path in [
    'c1/only.png',
    'c1/only.png.s',
    'c1/only.png.t',
    'c1/card.jpg',
    'c1/keep.png',
    'x/shared.png',
  ]) {
    await cache.write(path, Uint8List.fromList([1]));
  }
  final f = await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf');
  File(f)
    ..createSync(recursive: true)
    ..writeAsStringSync('x');
  return (p, h.dir, key, cache);
}

/// The messages that the tests remove from chat c1.
List<Message> targets(Phone p) => [
  for (final m in p.chat.history['c1']!)
    if (const ['ph', 'cd', 'doc1', 'sa'].contains(m.id)) m,
];

/// Which files of the removed messages are still on the phone.
Future<List<String>> left(FileAttachmentCache cache) async => [
  for (final path in [
    'c1/only.png',
    'c1/only.png.s',
    'c1/only.png.t',
    'c1/card.jpg',
  ])
    if (await cache.read(path) != null) path,
  if (File(await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf'))
      .existsSync())
    'doc1 file',
];

Future<bool> rowsGone(Phone p) async {
  final ids = await p.store.messageIds('c1');
  return !targets(p).any((m) => ids.contains(m.id));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    app = await Directory.systemTemp.createTemp('files-');
    messenger.setMockMethodCallHandler(channel, (call) async {
      final d = Directory('${app.path}/${call.method}')
        ..createSync(recursive: true);
      return d.path;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    if (app.existsSync()) app.deleteSync(recursive: true);
  });
  Future<void> emptyList(Phone p) async {
    p.chat.conversationsResult = const Ok([]);
    p.chat.history.clear();
    await p.c.read(conversationListProvider.notifier).refresh();
    await quiet();
    await quiet();
  }

  Future<void> check(bool ok) async {
    final auth = NoAccess(ok);
    final (p, _, _, cache) = await boot(auth: auth);
    await emptyList(p);
    expect(await p.store.messageIds('c1'), ok ? isEmpty : contains('ph'));
    expect(await cache.read('c1/only.png'), ok ? isNull : isNotNull);
    expect(auth.activations, 0);
  }

  test('no access and an empty list: nothing is removed', () => check(false));
  test('control: access and an empty list removes', () => check(true));

  test('no access, then access: the next empty list erases the files and the unsent text', () async {
    final auth = NoAccess(false);
    final (p, _, _, cache) = await boot(auth: auth);
    await p.c.read(draftStoreProvider).save('u1', 'c1', 'unsent words', null);
    expect(
      (await p.c.read(draftStoreProvider).load('u1', 'c1'))?.text,
      'unsent words',
      reason: 'fixture: text saved',
    );
    await emptyList(p);
    expect(await p.store.messageIds('c1'), contains('ph'));
    expect(await cache.read('c1/only.png'), isNotNull);
    expect(
      (await p.c.read(draftStoreProvider).load('u1', 'c1'))?.text,
      'unsent words',
      reason: 'nothing is erased without access',
    );
    auth.ok = true;
    await emptyList(p);
    expect(await p.store.messageIds('c1'), isEmpty);
    expect(await left(cache), isEmpty, reason: 'files still on the phone');
    expect(
      (await p.c.read(draftStoreProvider).load('u1', 'c1'))?.text,
      isNull,
      reason: 'unsent text of the erased chat still on the phone',
    );
    expect(auth.activations, 0);
  });

  test('access answered for another member: nothing is removed', () async {
    final auth = OtherMember();
    final (p, _, _, cache) = await boot(auth: auth);
    await emptyList(p);
    expect(await p.store.messageIds('c1'), contains('ph'));
    expect(await cache.read('c1/only.png'), isNotNull);
  });
}

class NoAccess extends CheckingAuth {
  NoAccess(this.ok) : super(session: true);
  bool ok;
  @override
  Future<Result<Member>> currentMember() async =>
      ok ? await super.currentMember() : const Err(DeniedFailure());
}

/// The list was asked for Maya; the access question answers for Bora.
class OtherMember extends NoAccess {
  OtherMember() : super(true);
  @override
  Future<Result<Member>> currentMember() async =>
      const Ok(Member(userId: 'u2', displayName: 'Bora'));
}

class HungCache implements AttachmentCache {
  HungCache(this.inner);
  final AttachmentCache inner;

  @override
  Future<Uint8List?> read(String path) => inner.read(path);

  @override
  Future<void> write(String path, Uint8List data) => inner.write(path, data);

  @override
  Future<void> clear() => inner.clear();

  @override
  Future<void> remove(String path) => Completer<void>().future;
}

// PART B
class FailingCache implements AttachmentCache {
  FailingCache(this.inner, this.failPath);
  final AttachmentCache inner;
  final String failPath;

  @override
  Future<Uint8List?> read(String path) => inner.read(path);

  @override
  Future<void> write(String path, Uint8List data) => inner.write(path, data);

  @override
  Future<void> clear() => inner.clear();

  @override
  Future<void> remove(String path) async {
    if (path == failPath) throw const FileSystemException('cannot delete');
    await inner.remove(path);
  }
}

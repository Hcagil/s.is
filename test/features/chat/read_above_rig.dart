// The whole app over a real on-phone store and a server that remembers what
// was read: somebody reads further up in an open chat and a message arrives.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import 'chat_gap_screen_rig.dart' show position, up;

const bob = Member(userId: 'u2', displayName: 'Bob');
const _paths = MethodChannel('plugins.flutter.io/path_provider');

Finder byKey(String key) => find.byKey(ValueKey(key));

/// What the server holds. It outlives an app run.
class ReadServer {
  ReadServer() {
    final t0 = DateTime.now().toUtc().subtract(const Duration(hours: 5));
    for (var i = 0; i < 120; i++) {
      rows.add(
        Message(
          id: 'c1-$i',
          conversationId: 'c1',
          senderId: 'u2',
          body: i == 10 ? 'needle' : 'hay $i',
          createdAt: t0.add(Duration(minutes: i)),
        ),
      );
    }
    readRows = rows.length;
  }

  final rows = <Message>[];

  /// How many rows count as read: what the sender's ticks and the number show.
  late int readRows;

  /// How often the app said "read".
  int told = 0;
  int get unread => rows.length - readRows;
}

class ReadChat extends NetChat {
  ReadChat(super.net, this.server) {
    history['c1'] = server.rows;
  }

  final ReadServer server;

  /// The app was killed: nothing it still does reaches the server.
  bool dead = false;

  @override
  Future<Result<void>> markRead(String conversationId) async {
    if (dead) return Completer<Result<void>>().future;
    if (await net.gate() case final failure?) return Err(failure);
    server.told++;
    server.readRows = server.rows.length;
    return super.markRead(conversationId);
  }

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final last = server.rows.last;
    conversationsResult = Ok([
      Conversation(
        id: 'c1',
        other: bob,
        lastMessage: last.body,
        lastMessageAt: last.createdAt,
        lastSenderId: last.senderId,
        unread: server.unread,
      ),
    ]);
    return super.conversations();
  }
}

late ReadServer server;
late ReadChat chat;
late Directory dir;
late String key;
final _dirs = <Directory>[];

Directory _newDir() {
  final d = Directory.systemTemp.createTempSync('read-above');
  _dirs.add(d);
  return d;
}

Future<void> setUpPhone() async {
  dir = _newDir();
  server = ReadServer();
  FlutterSecureStorage.setMockInitialValues({});
  key = await const StoreKey().loadOrCreate();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_paths, (call) async => dir.path);
}

void tearDownPhone() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_paths, null);
  for (final d in _dirs) {
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
  _dirs.clear();
}

ProviderContainer app(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(SisApp)));

Future<void> runApp(WidgetTester t, {bool online = true}) async {
  await startApp(
    t,
    net: Net()..up = online,
    dir: dir,
    key: key,
    rows: const [],
    history: const [],
    chatOf: (net) => chat = ReadChat(net, server),
  );
  t.view.physicalSize = const Size(800, 1200);
  await listStored(t);
  chat.confirmAllSubscription();
  await hop(t);
}

List<String> loaded(WidgetTester t) => [
  for (final m in app(t).read(messagesProvider).value ?? const <Message>[])
    m.id,
];

Future<void> openByTap(WidgetTester t) async {
  await t.tap(byKey('conversation-c1'));
  await until(
    t,
    'the open chat',
    () async =>
        find.byType(MessageScreen).evaluate().isNotEmpty &&
        loaded(t).isNotEmpty,
  );
  chat.confirmSubscription();
  await hop(t);
}

Finder _list() => find
    .descendant(
      of: find.byType(MessageScreen),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> readUp(WidgetTester t) async {
  for (var i = 0; i < 20 && up(t) < 700; i++) {
    await t.drag(_list(), const Offset(0, 300));
    await t.pump();
  }
  await hop(t);
  expect(up(t), greaterThan(600), reason: 'fixture: he reads further up');
}

Future<void> goDown(WidgetTester t) async {
  for (var i = 0; i < 100 && up(t) > 0; i++) {
    await t.drag(_list(), const Offset(0, -600));
    await t.pump(const Duration(milliseconds: 100));
  }
  await hop(t);
  expect(position(t).extentBefore, 0, reason: 'fixture: he is at the bottom');
}

/// A message of the other member reaches the server and the app.
Future<Message> arrives(WidgetTester t, String body) async {
  final m = Message(
    id: 'c1-new-${server.rows.length}',
    conversationId: 'c1',
    senderId: 'u2',
    body: body,
    createdAt: DateTime.now().toUtc(),
  );
  final before = _fileReadAt();
  chat.deliver(m);
  await hop(t);
  // The phone's file follows a few seconds later; without a time it stays so.
  for (var i = 0; before != null && _fileReadAt() == before; i++) {
    if (i == 60) fail('the file did not follow the new message');
    await t.pump(const Duration(seconds: 1));
    await hop(t);
  }
  expect(
    server.rows.where((r) => r.id == m.id),
    hasLength(1),
    reason: 'fixture: on the server once',
  );
  return m;
}

/// The system's back button: the screen is really popped.
Future<void> leave(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await hop(t);
  await hop(t);
  expect(find.byType(MessageScreen), findsNothing, reason: 'fixture: he left');
}

/// The number at the chat in the list; 0 when there is none.
int number(WidgetTester t) {
  final f = find.descendant(
    of: byKey('unread-c1'),
    matching: find.byType(Text),
    matchRoot: true,
  );
  if (f.evaluate().isEmpty) return 0;
  return int.parse(t.widget<Text>(f.first).data!);
}

/// The phone's own file tells the notification code up to when a chat was
/// read; a notification of [m] is not shown when that is not before it.
bool silenced(Message m) {
  final readAt = _fileReadAt();
  return readAt != null && readAt >= m.createdAt.millisecondsSinceEpoch;
}

int? _fileReadAt() {
  final root = jsonDecode(
    File('${dir.path}/chat_list.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final row = (root['list']! as List).cast<Map<String, Object?>>().singleWhere(
    (r) => r['id'] == 'c1',
  );
  return row['readAt'] as int?;
}

Future<void> lifecycle(WidgetTester t, List<AppLifecycleState> states) async {
  for (final s in states) {
    t.binding.handleAppLifecycleStateChanged(s);
    await t.pump();
  }
  await hop(t);
}

/// The app is killed: the next run finds the files as they were at that
/// moment, and nothing of the ending reaches the server.
Future<void> killAndStart(WidgetTester t, {bool online = true}) async {
  final before = dir;
  final after = _newDir();
  for (final f in before.listSync().whereType<File>()) {
    f.copySync('${after.path}/${f.uri.pathSegments.last}');
  }
  chat.dead = true;
  await endApp(t);
  dir = after;
  await runApp(t, online: online);
}

Future<void> endApp(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
  await hop(t);
}

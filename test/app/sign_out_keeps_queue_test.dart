// Signing out while the store on the phone is busy and neither its file nor
// its key can be deleted: signing out goes on. What waited is never sent or
// shown under another account, and for the same account it is emptied before
// anything loads. The whole app over a real store file.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/staff_registry_controller.dart';
import 'package:sis/features/chat/presentation/video_player_page.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../features/profile/settings_and_menu_test.dart' show config;
import '../support/drift_stores.dart';
import '../support/fakes.dart';
import '../support/offline_app.dart' show hop, until;
import '../support/video_fakes.dart';

const maya = Member(userId: 'u1', displayName: 'Maya');
const bora = Member(userId: 'u9', displayName: 'Bora');
const bob = Conversation(
  id: 'c1',
  other: Member(userId: 'ub', displayName: 'Bob Stone'),
  lastMessage: 'hi',
);

Finder byKey(String k) => find.byKey(ValueKey(k));
final signInButton = find.text('Continue with Google');

/// One phone: its folder, its key and the server outlive an app run.
class SisPhone {
  SisPhone(this.dir, this.key);
  final Directory dir;
  final String key;
  bool stuck = false;
  int keyDeletes = 0;
  final chat = FakeChat()
    ..conversationsResult = const Ok([bob])
    ..sendResult = const Err(NetworkFailure('offline', retryable: true));

  sql.Database _raw() {
    final raw = sql.sqlite3.open(storeFileIn(dir).path);
    raw.execute("PRAGMA key = \"x'$key'\";");
    raw.execute('PRAGMA busy_timeout = 0');
    return raw;
  }

  /// Unsent messages in the file.
  int waiting() {
    if (!storeFileIn(dir).existsSync()) return 0;
    final raw = _raw();
    try {
      final there = raw.select(
        "SELECT name FROM sqlite_master WHERE name = 'send_queue'",
      );
      if (there.isEmpty) return 0;
      return raw.select('SELECT count(*) AS n FROM send_queue').first['n']
          as int;
    } finally {
      raw.close();
    }
  }

  Future<void> seed() async {
    final s = driftStore('u1', dir, key);
    await DriftSendQueueStore(s).save('u1', [
      for (var i = 0; i < 3; i++)
        QueuedRecord(
          id: 'q$i',
          conversationId: 'c1',
          createdAt: DateTime(2026, 10, 12, 9, i),
          body: 'unsent $i',
        ),
    ]);
    await s.close();
  }

  Future<void> start(WidgetTester t, FakeAuth auth) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          staffRegistryRepositoryProvider.overrideWithValue(
            StaffRegistryFake(),
          ),
          deviceVideosProvider.overrideWithValue(DeviceVideosFake()),
          videoPlaybackFactoryProvider.overrideWithValue(
            VideoPlaybackFactoryFake(),
          ),
          videoSharerProvider.overrideWithValue(VideoSharerFake()),
          videoSurfaceProvider.overrideWithValue((_) => const SizedBox()),
          runtimeConfigProvider.overrideWithValue(config),
          authRepositoryProvider.overrideWithValue(auth),
          updateRepositoryProvider.overrideWithValue(FakeUpdate()),
          chatRepositoryProvider.overrideWithValue(chat),
          presenceRepositoryProvider.overrideWithValue(PresenceFake()),
          profileRepositoryProvider.overrideWithValue(
            ProfileFake(
              profile: OwnProfile(
                userId: auth.member.userId,
                displayName: auth.member.displayName,
                tag: 'somebody',
                onboardingDone: true,
              ),
            ),
          ),
          pushSourceProvider.overrideWithValue(PushSourceFake()),
          pushRegistryProvider.overrideWithValue(PushRegistryFake()),
          attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
          messageStoreProvider.overrideWith((ref) {
            final store = DriftMessageStore(
              ownerId: ref.watch(currentUserIdProvider) ?? '',
              file: () async => storeFileIn(dir),
              key: () async => key,
              deleteKey: () async {
                keyDeletes++;
                if (stuck) throw const FileSystemException('key store locked');
              },
            );
            ref.onDispose(store.close);
            return store;
          }),
          chatListSnapshotStoreProvider.overrideWith(
            (ref) => DriftChatListSnapshotStore(
              ref.watch(messageStoreProvider) as DriftMessageStore,
            ),
          ),
          sendQueueStoreProvider.overrideWith(
            (ref) => DriftSendQueueStore(
              ref.watch(messageStoreProvider) as DriftMessageStore,
            ),
          ),
        ],
        child: const SisApp(),
      ),
    );
    await hop(t);
    await hop(t);
  }

  /// While [body] runs the file is held by another connection and nothing in
  /// the folder can be deleted, nor the key.
  Future<void> whileStuck(WidgetTester t, Future<void> Function() body) async {
    final raw = _raw();
    addTearDown(raw.close);
    await until(t, 'the lock', () async {
      if (!raw.autocommit) return true;
      try {
        raw.execute('BEGIN EXCLUSIVE');
        return true;
      } on sql.SqliteException catch (_) {
        return false;
      }
    });
    stuck = true;
    Process.runSync('chmod', ['555', dir.path]);
    try {
      await body();
    } finally {
      Process.runSync('chmod', ['755', dir.path]);
      stuck = false;
      raw.execute('ROLLBACK');
      raw.close();
    }
  }
}

Future<void> tapAndWait(WidgetTester t, String key) async {
  await until(t, key, () async => byKey(key).evaluate().isNotEmpty);
  await t.tap(byKey(key));
  await hop(t);
}

Future<void> end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
  await hop(t);
}

/// Maya has three unsent messages and signs out while the store is stuck.
Future<FakeAuth> signedOutStuck(WidgetTester t, SisPhone phone) async {
  await t.runAsync(phone.seed);
  final auth = FakeAuth(session: true, member: maya);
  await phone.start(t, auth);
  await tapAndWait(t, 'home-settings');
  await tapAndWait(t, 'settings-account');
  await phone.whileStuck(t, () async {
    await tapAndWait(t, 'account-sign-out');
    await until(
      t,
      'the sign-in page',
      () async => signInButton.evaluate().isNotEmpty,
    );
    await until(t, 'the key', () async => phone.keyDeletes > 0);
    for (var i = 0; i < 20; i++) {
      await hop(t);
    }
  });
  expect(auth.signOuts, 1, reason: 'signing out did not go on');
  expect(phone.waiting(), 3, reason: 'fixture: nothing could be deleted');
  return auth;
}

/// [who] signs in with a good connection; nothing of the old line is sent or
/// shown, now or later, and it is off the phone.
Future<void> nothingAfterSignIn(
  WidgetTester t,
  SisPhone phone,
  FakeAuth auth,
  Member who,
) async {
  phone.chat.sendResult = null;
  final before = phone.chat.sent.length;
  auth.member = who;
  await t.tap(signInButton);
  await hop(t);
  await tapAndWait(t, 'conversation-c1');
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(seconds: 15));
    await hop(t);
    expect(
      find.textContaining('unsent', findRichText: true),
      findsNothing,
      reason: 'shown again',
    );
    expect(phone.chat.sent.skip(before), isEmpty, reason: 'sent after all');
  }
  await end(t);
  expect(phone.waiting(), 0, reason: 'still on the phone');
}

void main() {
  late SisPhone phone;
  setUp(() async {
    final dir = Directory.systemTemp.createTempSync('sign-out-queue');
    addTearDown(() => dir.deleteSync(recursive: true));
    FlutterSecureStorage.setMockInitialValues({});
    phone = SisPhone(dir, await const StoreKey().loadOrCreate());
  });

  testWidgets(
    'the same account signs in again: the old line is emptied before anything is sent',
    (WidgetTester t) async {
      final auth = await signedOutStuck(t, phone);
      await nothingAfterSignIn(t, phone, auth, maya);
    },
  );

  testWidgets(
    'the app starts again, then the same account signs in: the same',
    (WidgetTester t) async {
      await signedOutStuck(t, phone);
      await end(t);
      final auth = FakeAuth(member: maya);
      await phone.start(t, auth);
      await nothingAfterSignIn(t, phone, auth, maya);
    },
  );

  testWidgets('control: another account signs in: nothing is sent or shown', (
    WidgetTester t,
  ) async {
    final auth = await signedOutStuck(t, phone);
    await nothingAfterSignIn(t, phone, auth, bora);
  });
}

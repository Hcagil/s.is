import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/data/private_chat_list.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/data/local_push_display.dart';

import '../chat/data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

// A MISSING list ('sis.private_chats') means "private" when a notification is
// drawn. After a sign-in and one start an empty list '[]' is written when there
// is no private chat; it is wiped and written again when the member changes.
void main() {
  late StoreHarness h;
  late String key;
  final opened = <DriftMessageStore>[];

  DriftMessageStore open({required String owner}) {
    final s = h.open(owner: owner, key: key);
    opened.add(s);
    return s;
  }

  DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  Future<String?> raw() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString('sis.private_chats');
  }

  Future<DriftMessageStore> start(String owner) async {
    await LocalPushDisplay.forUser(owner);
    final s = open(owner: owner);
    await codes(s).heldSince('x');
    return s;
  }

  Future<void> waitRaw(bool Function(String?) ok, String why) async {
    for (var i = 0; i < 120; i++) {
      final v = await raw();
      if (ok(v)) return;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    fail('$why, got ${await raw()}');
  }

  const channel = MethodChannel('sis/notifications');

  void setMockMethodCallHandler(
    MethodChannel c,
    Future<Object?> Function(MethodCall)? h,
  ) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(c, h);
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    h = await StoreHarness.create();
    key = await h.newKey();
    opened.clear();
    addTearDown(() async {
      for (final o in opened) {
        await o.close();
      }
    });

    setMockMethodCallHandler(channel, (MethodCall call) async => null);
    addTearDown(() {
      setMockMethodCallHandler(channel, null);
    });
  });

  test(
    'after sign-in and a start with no private chat an empty list is written',
    () async {
      expect(await raw(), isNull);
      final s = await start('member-a');
      await waitRaw((v) => v == '[]', 'no empty list written');
      await s.close();
    },
  );

  test(
    'iPhone: the empty list is also given to the notification side',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final calls = <String>[];
      setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add('${call.method} ${call.arguments}');
        return null;
      });
      final s = await start('member-a');
      await waitRaw(
        (_) => calls.contains('addPrivateChats []'),
        'the iPhone side never got an empty list',
      );
      await s.close();
    },
  );

  test('another member: wiped, then an empty list is written again', () async {
    final s1 = await start('member-a');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', '["c1"]');
    await s1.close();

    final h2 = await StoreHarness.create();
    final key2 = await h2.newKey();
    await LocalPushDisplay.forUser('member-b');
    final s2 = h2.open(owner: 'member-b', key: key2);
    opened.add(s2);
    await codes(s2).heldSince('x');
    await waitRaw((v) => v == '[]', 'no empty list for the next member');
    await s2.close();
  });

  test(
    'control - a private chat from before is listed, never an empty list',
    () async {
      final s1 = open(owner: 'member-a');
      await codes(s1).markHeld('c1', at(5));
      await s1.close();

      SharedPreferences.setMockInitialValues({});
      final seen = <String?>{};
      final s2 = await start('member-a');
      seen.add(await raw());
      await waitRaw((v) {
        seen.add(v);
        return v != null && v.contains('c1');
      }, 'c1 not listed');
      expect(seen, isNot(contains('[]')));
      await s2.close();
    },
  );

  test(
    'control - an id the notification side added stays at the next start',
    () async {
      await LocalPushDisplay.forUser('member-a');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('sis.private_chats', '["c-native"]');
      final s = await start('member-a');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await raw(), contains('c-native'));
      await s.close();
    },
  );

  test('another member, the store opened before the wipe: an empty list is '
      'still written', () async {
    await LocalPushDisplay.forUser('member-a');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', '["c-old"]');
    final s = open(owner: 'member-b');
    await codes(s).heldSince('x');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await LocalPushDisplay.forUser('member-b');
    await waitRaw((v) => v == '[]', 'no empty list after the wipe');
    await s.close();
  });

  test('another member with a private chat, the store opened before the wipe: '
      'the list is never just empty', () async {
    await LocalPushDisplay.forUser('member-a');
    final s = open(owner: 'member-b');
    await codes(s).markHeld('c1', at(5));
    await waitRaw((v) => v != null && v.contains('c1'), 'setup: c1 listed');
    await LocalPushDisplay.forUser('member-b');
    for (var i = 0; i < 40; i++) {
      expect(await raw(), isNot('[]'), reason: 'c1 is private, not listed');
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await s.close();
  });

  test('a list begun by a notification is made full at the start', () async {
    await LocalPushDisplay.forUser('member-a');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', jsonEncode(['*', 'c-native']));
    final s = await start('member-a');
    await waitRaw(
      (v) => v != null && !v.contains('*'),
      'the incomplete mark stays',
    );
    expect(jsonDecode((await raw())!), ['c-native']);
    await s.close();
  });

  test('adding ids drops the incomplete mark and keeps the ids', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', jsonEncode(['*', 'c1']));
    await addPrivateChats(['c2']);
    expect(jsonDecode((await raw())!), unorderedEquals(['c1', 'c2']));
  });

  test('the incomplete mark is never a listed chat', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', jsonEncode(['*', 'c1']));
    expect(await isPrivateChatListed('*'), isFalse);
    expect(await isPrivateChatListed('c2'), isFalse);
    expect(await isPrivateChatListed('c1'), isTrue);
  });

  test('another member, the store opened before the wipe: only own private '
      'chats are listed again', () async {
    await LocalPushDisplay.forUser('member-a');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', jsonEncode(['*', 'c-old']));
    final s = open(owner: 'member-b');
    await codes(s).markHeld('c1', at(5));
    await waitRaw((v) => v != null && v.contains('c1'), 'setup: c1 listed');
    await LocalPushDisplay.forUser('member-b');
    await waitRaw((v) => v != null && v.contains('c1'), 'c1 not listed again');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(jsonDecode((await raw())!), ['c1']);
    await s.close();
  });

  test('control - nobody signed in: nothing is written', () async {
    await LocalPushDisplay.forUser(null);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await raw(), isNull);
  });
}

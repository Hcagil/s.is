import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../chat/data/store/store_harness.dart' show StoreHarness, at;

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore app;
  final opened = <DriftMessageStore>[];

  DriftMessageStore open({String owner = 'u1'}) {
    final s = h.open(owner: owner, key: key);
    opened.add(s);
    return s;
  }

  DriftSecurityCodeStore codes(DriftMessageStore s) => DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _PickleKey(),
  );

  Future<List<String>> listed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final json = prefs.getString('sis.private_chats');
    if (json == null) return [];
    return List<String>.from(jsonDecode(json));
  }

  final calls = <String>[];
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
    app = open();
    await app.close();

    calls.clear();
    setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add('${call.method} ${call.arguments}');
      return null;
    });
    addTearDown(() {
      setMockMethodCallHandler(channel, null);
    });
  });

  Future<void> waitListed(String id) async {
    for (var i = 0; i < 200; i++) {
      final list = await listed();
      if (list.contains(id)) return;
      await Future.delayed(const Duration(milliseconds: 25));
    }
    fail('id $id not listed after 5s, calls: ${calls.join(', ')}');
  }

  test('a mark set while the app runs adds the id', () async {
    final s = open();
    await codes(s).markHeld('c1', at(5));
    await waitListed('c1');
    await s.close();
  });

  test('marks from before are added at start', () async {
    final s1 = open();
    await codes(s1).markHeld('c1', at(5));
    await s1.close();

    SharedPreferences.setMockInitialValues({});
    final s2 = open();
    await codes(s2).heldSince('c1');
    await waitListed('c1');
    await s2.close();
  });

  test('another member\'s marks never reach the list', () async {
    final s2 = open(owner: 'u2');
    await codes(s2).markHeld('c-other', at(5));
    await waitListed('c-other');
    await s2.close();

    SharedPreferences.setMockInitialValues({});
    final s1 = open(owner: 'u1');
    await codes(s1).heldSince('x');
    await codes(s1).markHeld('c-own', at(5));
    await waitListed('c-own');
    await s1.close();

    final list = await listed();
    expect(list, contains('c-own'));
    expect(list, isNot(contains('c-other')));
  });

  test('a throwing channel breaks nothing', () async {
    final original = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = original;
    });

    setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add('${call.method} ${call.arguments}');
      throw PlatformException(code: 'x');
    });

    final s = open();
    await codes(s).markHeld('c1', at(5));
    await waitListed('c1');
    await s.close();

    final s2 = open();
    await codes(s2).markHeld('c2', at(5));
    await waitListed('c2');
    expect(calls.where((c) => c.startsWith('addPrivateChats')), isNotEmpty);
    await s2.close();
  });
}

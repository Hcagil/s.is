import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'data/store/store_harness.dart';
import '../../support/store_asked.dart';

Future<List<String>> holding(DriftMessageStore store, String text) =>
    store.run<List<String>>(
      <String>[],
      (db) async {
        final tables = await db
            .customSelect(
              "SELECT name FROM sqlite_master WHERE type='table'",
            )
            .get();
        final result = <String>[];
        for (final t in tables) {
          final name = t.read<String>('name');
          try {
            final rows = await db
                .customSelect('SELECT * FROM "$name"')
                .get();
            for (final r in rows) {
              if (r.data.values.any((v) => '$v'.contains(text))) {
                result.add(name);
                break;
              }
            }
          } catch (_) {
            // ignore tables that cannot be read
          }
        }
        return result;
      },
    );

const secret = 'quartzsecret';

Future<DriftMessageStore> setupStore() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final store = h.open(owner: 'u1', key: key);
  addTearDown(store.close);
  await store.upsertAll([
    msg('v0', body: secret, sender: 'u2', t: 0),
  ]);
  await store.reconcilePage(
    'c1',
    [
      msg('z', body: 'later', sender: 'u2', t: 100),
    ],
    asked: await store.heldIds('c1'),
    reachedStart: false,
  );
  return store;
}

final vanishedRow = msg(
  'v0',
  body: '',
  sender: 'u2',
  t: 0,
  deletion: MessageDeletion.vanished,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('control: before the older page the store holds the text',
      () async {
    final store = await setupStore();
    expect(await holding(store, secret), isNotEmpty);
  });

  test('a vanished message in an older page leaves no text in the store',
      () async {
    final store = await setupStore();
    await store.extendOlder(
      'c1',
      [vanishedRow],
      reachedStart: false,
    );
    expect(await holding(store, secret), isEmpty);
    expect(await holding(store, 'later'), isNotEmpty);
  });

  test('control: a vanished message in a newest page leaves no text',
      () async {
    final store = await setupStore();
    await store.writePage([vanishedRow], []);
    expect(await holding(store, secret), isEmpty);
  });
}

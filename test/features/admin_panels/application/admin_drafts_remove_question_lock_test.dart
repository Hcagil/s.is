import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/domain/admin_draft_store.dart';

/// Fake store that simulates a slow phone storage.
class _SlowStore implements AdminDraftStore {
  Map<String, String> saved = {};
  final List<Map<String, String>> saves = [];

  @override
  Future<Map<String, String>> load() async {
    await Future<void>.delayed(Duration.zero);
    return Map.of(saved);
  }

  @override
  Future<void> save(Map<String, String> drafts) async {
    await Future<void>.delayed(Duration.zero);
    saves.add(Map.of(drafts));
    saved = Map.of(drafts);
  }

  @override
  Future<void> clear() async {
    await Future<void>.delayed(Duration.zero);
    saved = {};
  }
}

void main() {
  late AdminDrafts d;
  late _SlowStore store;

  setUp(() {
    store = _SlowStore();
    d = AdminDrafts(store);
  });

  tearDown(() {
    d.dispose();
  });

  test(
    'removing a question takes both of its keys away in one change',
    () async {
      store.saved = {'q:Q-1': 'typed', 'qc:Q-1': 'record', 'talk:c2': 'other'};

      await d.read('talk:c2'); // load initial state
      await d.removeQuestion('Q-1');
      await d.flush();
      await pumpEventQueue();

      expect(store.saved, {'talk:c2': 'other'});

      for (final m in store.saves) {
        final hasQ = m.containsKey('q:Q-1');
        final hasQc = m.containsKey('qc:Q-1');
        expect(
          hasQ == hasQc,
          isTrue,
          reason: 'a partial removal should not happen',
        );
      }
    },
  );

  for (var step = 0; step <= 12; step++) {
    test(
      'the lock falls $step steps into the removal: gone, and nothing held in memory',
      () async {
        store.saved = {
          'q:Q-1': 'typed',
          'qc:Q-1': 'record',
          'talk:c2': 'other',
        };

        await d.read('talk:c2'); // load initial state
        final r = d.removeQuestion('Q-1');

        for (var i = 0; i < step; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        await d.forget(); // lock
        await r; // finish removal
        await d.flush();
        await pumpEventQueue();

        expect(
          store.saved,
          {'talk:c2': 'other'},
          reason: 'the question is gone from the phone, the other draft stays',
        );

        store.saved = {'talk:c2': 'changed behind'};
        expect(
          await d.read('talk:c2'),
          'changed behind',
          reason: 'read from the phone again, not from memory',
        );
      },
    );
  }

  test(
    'removing a question while locked: gone, and nothing held in memory',
    () async {
      store.saved = {'q:Q-1': 'typed', 'qc:Q-1': 'record', 'talk:c2': 'other'};

      // Nothing was read since the lock, so no draft is in memory.
      await d.removeQuestion('Q-1');
      await pumpEventQueue();

      expect(store.saved, {
        'talk:c2': 'other',
      }, reason: 'the question is gone from the phone, the other draft stays');

      store.saved = {'talk:c2': 'changed behind'};
      expect(
        await d.read('talk:c2'),
        'changed behind',
        reason: 'read from the phone again, not from memory',
      );
    },
  );
}

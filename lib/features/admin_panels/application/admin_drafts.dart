import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/admin_draft_store.dart';
import '../domain/admin_question_draft.dart';

/// Where the unsent panel text is kept on the phone (set in main; memory only until then).
final adminDraftStoreProvider = Provider<AdminDraftStore>(
  (_) => MemoryAdminDraftStore(),
);

/// Longest saved draft in characters, like the up-message limit.
const adminDraftMax = 3000;

/// Typing waits this long before the draft is written.
const adminDraftDebounce = Duration(milliseconds: 500);

String adminTalkDraftKey(String? conv) => 'talk:${conv ?? 'new'}';

String adminQuestionDraftKey(String id) => 'q:$id';

/// The key of the chosen option / Save record of one question.
String adminChoiceDraftKey(String id) => 'qc:$id';

final adminDraftsProvider = Provider<AdminDrafts>((ref) {
  final d = AdminDrafts(ref.read(adminDraftStoreProvider));
  ref.onDispose(d.dispose);
  return d;
});

/// Unsent panel text by key: debounced writes, nothing loaded before the first read (the panels are unlocked by then). A load still running when [forget] or [wipe] is called is dropped.
class AdminDrafts {
  AdminDrafts(this._store);

  final AdminDraftStore _store;
  Map<String, String>? _cache;
  Future<Map<String, String>>? _loading;
  Timer? _timer;
  int _gen = 0;
  // Sent keys a later load must not restore, until the next save.
  final Set<String> _removed = {};
  Future<Map<String, String>> _all() {
    final gen = _gen;
    return _loading ??= _store.load().then((m) {
      if (gen == _gen) {
        _cache = m; // a late load after wipe/forget is dropped
        _removed.forEach(m.remove);
      }
      return m;
    });
  }

  // Once loaded, the copy in memory is used at once (no wait for the load future).
  Future<String> read(String key) async => (_cache ?? await _all())[key] ?? '';

  /// Blank text removes the draft; longer text is cut to [adminDraftMax].
  Future<void> write(String key, String text) async {
    final gen = _gen;
    final m = _cache ?? await _all();
    if (gen != _gen) return;
    _removed.remove(key);
    if (text.trim().isEmpty) {
      m.remove(key);
    } else {
      m[key] = text.length > adminDraftMax
          ? text.substring(0, adminDraftMax)
          : text;
    }
    _schedule();
  }

  /// Removes one draft now (it was sent).
  Future<void> remove(String key) async {
    final m = await _all();
    _removed.add(key);
    if (m.remove(key) != null) await flush();
  }

  /// Stores the choice record of one question; null removes it. Never cut to a length.
  Future<void> writeChoice(String id, String? record) async {
    final key = adminChoiceDraftKey(id);
    final gen = _gen;
    final m = _cache ?? await _all();
    if (gen != _gen) return;
    _removed.remove(key);
    if (record == null) {
      m.remove(key);
    } else {
      m[key] = record;
    }
    _schedule();
  }

  /// Removes the text and the choice of one question now.
  Future<void> removeQuestion(String id) async {
    final qKey = adminQuestionDraftKey(id);
    final cKey = adminChoiceDraftKey(id);
    await remove(qKey);
    await remove(cKey);
  }

  /// Every stored choice record by question id.
  Future<Map<String, AdminQuestionChoice>> choices() async {
    final prefix = adminChoiceDraftKey('');
    return {
      for (final e in (await _all()).entries)
        if (e.key.startsWith(prefix))
          e.key.substring(prefix.length): ?AdminQuestionChoice.tryParse(
            e.value,
          ),
    };
  }

  /// Marks the record of question [id] as on its way; written at once.
  Future<void> markSent(String id, AdminSentMark mark) => _mark(id, mark);

  /// The computer refused the answer: the record is ready to send again.
  Future<void> unmarkSent(String id) => _mark(id, null);

  Future<void> _mark(String id, AdminSentMark? mark) async {
    // Nothing was loaded = the panels are locked: keep nothing in memory after.
    final locked = _loading == null;
    final key = adminChoiceDraftKey(id);
    final m = await _all();
    final choice = AdminQuestionChoice.tryParse(m[key] ?? '');
    if (choice != null) {
      m[key] = choice.withSent(mark).encode();
      await flush();
    }
    if (locked) {
      _cache = null;
      _loading = null;
    }
  }

  /// Drops drafts under [prefix] whose id is not in [live].
  Future<void> prune(String prefix, Set<String> live) async {
    final gen = _gen;
    final m = await _all();
    if (gen != _gen) return;
    final dead = [
      for (final k in m.keys)
        if (k.startsWith(prefix) && !live.contains(k.substring(prefix.length)))
          k,
    ];
    if (dead.isEmpty) return;
    dead.forEach(m.remove);
    _schedule();
  }

  /// Writes now (leaving a box, app in background).
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final m = _cache;
    if (m != null) {
      _removed.clear();
      await _store.save(Map.of(m));
    }
  }

  /// Writes, then drops the memory copy (panels locked).
  Future<void> forget() async {
    await flush();
    _gen++;
    _cache = null;
    _loading = null;
  }

  /// Sign-out: removes the saved drafts and the memory copy.
  Future<void> wipe() async {
    _gen++;
    _timer?.cancel();
    _timer = null;
    _cache = null;
    _loading = null;
    _removed.clear();
    await _store.clear();
  }

  void dispose() => _timer?.cancel();

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(adminDraftDebounce, () => unawaited(flush()));
  }
}

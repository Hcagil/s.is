import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/admin_draft_store.dart';
import '../domain/admin_out_record.dart';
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
  Future<void>? _clearing; // a running wipe: no load starts before it ends
  Timer? _timer;
  int _gen = 0;
  // Counts wipe() calls: a change that waited through one writes nothing.
  int _wipes = 0;
  // Text and choices written before a load ended: survives forget(), never wipe(). '' = remove.
  final Map<String, String> _pending = {};
  // Sent keys a later load must not restore, until the next save.
  final Set<String> _removed = {};
  Future<Map<String, String>> _all() {
    final gen = _gen;
    final clearing = _clearing;
    return _loading ??=
        (clearing == null ? _store.load() : clearing.then((_) => _store.load()))
            .then((m) {
              if (gen == _gen) {
                _cache = m; // a late load after wipe/forget is dropped
                _removed.forEach(m.remove);
              }
              return m;
            });
  }

  // Once loaded, the copy in memory is used at once (no wait for the load future).
  // A read that a wipe overtook answers nothing.
  Future<String> read(String key) async {
    final wipes = _wipes;
    final v = _pending[key] ?? (_cache ?? await _all())[key] ?? '';
    return wipes == _wipes ? v : '';
  }

  /// Blank text removes the draft; longer text is cut to [adminDraftMax].
  Future<void> write(String key, String text) => _put(
    key,
    text.trim().isEmpty
        ? ''
        : text.length > adminDraftMax
        ? text.substring(0, adminDraftMax)
        : text,
  );

  /// Writes one draft at once, also while the panels lock: nothing stays in memory after.
  Future<void> keep(String key, String text) {
    _pending.remove(key); // older typed text must not be written over it
    return _change((m) {
      _removed.remove(key);
      m[key] = text.length > adminDraftMax
          ? text.substring(0, adminDraftMax)
          : text;
      return true;
    }, current: true);
  }

  /// Removes one draft now (it was sent); with [ifText], only when it still holds that text.
  Future<void> remove(String key, {String? ifText}) async {
    // Sent while the first read still runs: the waiting write turns into a removal.
    final waiting = _pending[key];
    if (waiting != null && (ifText == null || waiting.trim() == ifText)) {
      _pending[key] = '';
    }
    await _change((m) {
      if (ifText != null && (m[key] ?? '').trim() != ifText) return false;
      _removed.add(key);
      return m.remove(key) != null;
    });
  }

  /// Stores the choice record of one question; null removes it. Never cut to a length.
  Future<void> writeChoice(String id, String? record) =>
      _put(adminChoiceDraftKey(id), record ?? '');

  Future<void> _put(String key, String value) async {
    void set(Map<String, String> m, String v) {
      _pending.remove(key);
      _removed.remove(key);
      if (v.isEmpty) {
        m.remove(key);
      } else {
        m[key] = v;
      }
    }

    final cache = _cache;
    if (cache != null) {
      set(cache, value);
      _schedule();
      return;
    }
    final gen = _gen;
    _pending[key] = value;
    await _change((m) {
      final v = _pending[key];
      if (v == null) return false;
      set(m, v);
      if (gen != _gen) return true; // locked meanwhile: written at once
      _schedule();
      return false;
    }, current: true);
  }

  /// Removes the text and the choice of one question now.
  Future<void> removeQuestion(String id) async {
    final qKey = adminQuestionDraftKey(id);
    final cKey = adminChoiceDraftKey(id);
    for (final k in [qKey, cKey]) {
      if (_pending.containsKey(k)) _pending[k] = '';
    }
    await _change((m) {
      _removed.add(qKey);
      _removed.add(cKey);
      final a = m.remove(qKey) != null;
      final b = m.remove(cKey) != null;
      return a || b;
    });
  }

  /// Every stored choice record by question id.
  Future<Map<String, AdminQuestionChoice>> choices() async {
    final prefix = adminChoiceDraftKey('');
    final wipes = _wipes;
    // Records still waiting for the first read count too.
    final all = {...await _all(), ..._pending};
    if (wipes != _wipes) return {}; // overtaken by a wipe, as in read()
    return {
      for (final e in all.entries)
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

  /// Changes the loaded map and writes at once. Nothing loaded before = the panels are locked: nothing stays in memory after.
  /// [current]: the edit must land in the newest load (a remove also works on an older one, through [_removed]).
  Future<void> _change(
    bool Function(Map<String, String> m) edit, {
    bool current = false,
  }) async {
    final wipes = _wipes;
    bool locked;
    int gen;
    Map<String, String> m;
    do {
      locked = _loading == null;
      gen = _gen;
      m = await _all();
      if (wipes != _wipes) return;
    } while (gen != _gen && (current || _loading == null));
    // Another change that waited for the same load may have dropped the cache.
    final changed = edit(m);
    if (changed && _cache == null && gen == _gen) {
      await _store.save(Map.of(m));
    } else if (changed) {
      await flush();
    }
    if (locked && _timer == null && gen == _gen) {
      _cache = null;
      _loading = null;
    }
  }

  Future<void> _mark(String id, AdminSentMark? mark) async {
    final key = adminChoiceDraftKey(id);
    // A record still waiting for the first read gets the mark too.
    final waiting = AdminQuestionChoice.tryParse(_pending[key] ?? '');
    if (waiting != null) _pending[key] = waiting.withSent(mark).encode();
    await _change((m) {
      final choice = AdminQuestionChoice.tryParse(m[key] ?? '');
      if (choice == null) return false;
      m[key] = choice.withSent(mark).encode();
      return true;
    });
  }

  /// Writes the record of a send at the tap; a record the server already took is kept as it is.
  Future<void> putOut(AdminOutRecord r, DateTime now) {
    final key = '$adminOutPrefix${r.answerId}';
    return _change((m) {
      final existing = AdminOutRecord.tryParse(m[key] ?? '');
      if (existing != null && existing.sent.upSeq > 0) return false;
      _removed.remove(key);
      m[key] = r.encode();
      _dropOld(m, now);
      return true;
    }, current: true);
  }

  /// Changes an existing record only, so nothing comes back after a wipe. A null result removes it.
  Future<void> updateOut(
    String answerId,
    AdminOutRecord? Function(AdminOutRecord r) edit,
  ) {
    final key = '$adminOutPrefix$answerId';
    return _change((m) {
      final r = AdminOutRecord.tryParse(m[key] ?? '');
      if (r == null) return false;
      final next = edit(r);
      if (next == null) {
        _removed.add(key);
        m.remove(key);
      } else {
        m[key] = next.encode();
      }
      return true;
    }, current: true);
  }

  /// Every kept record, oldest first; too old ones are dropped.
  Future<List<AdminOutRecord>> outRecords(DateTime now) async {
    final wipes = _wipes;
    var out = <AdminOutRecord>[];
    await _change((m) {
      final changed = _dropOld(m, now);
      out = _outs(m).values.toList()
        ..sort((a, b) => a.sent.at.compareTo(b.sent.at));
      return changed;
    }, current: true);
    return wipes == _wipes ? out : [];
  }

  /// The id of a send of the same content whose call failed; null when none or nothing is loaded.
  String? failedOutId(Map<String, Object?> message) {
    for (final r in _outs(_cache ?? const {}).values) {
      if (r.failed && r.sameSend(message)) return r.answerId;
    }
    return null;
  }

  /// He changed the box of [conv]: a failed send of other text is forgotten.
  Future<void> dropFailedTalk(String? conv, String text) async {
    if (!_outs(_cache ?? const {}).values.any((r) => r.failed)) return;
    final trimmed = text.trim();
    await _change((m) {
      final dead = [
        for (final e in _outs(m).entries)
          if (e.value.failed &&
              e.value.sent.message['kind'] == 'talk' &&
              e.value.sent.message['conv'] == conv &&
              e.value.sent.message['text'] != trimmed)
            e.key,
      ];
      for (final k in dead) {
        _removed.add(k);
        m.remove(k);
      }
      return dead.isNotEmpty;
    });
  }

  /// The readable records of [m] by key.
  Map<String, AdminOutRecord> _outs(Map<String, String> m) => {
    for (final e in m.entries)
      if (e.key.startsWith(adminOutPrefix))
        e.key: ?AdminOutRecord.tryParse(e.value),
  };

  /// Removes records older than [adminOutKeep] and, past [adminOutMax], the oldest.
  bool _dropOld(Map<String, String> m, DateTime now) {
    final limit = now.subtract(adminOutKeep).millisecondsSinceEpoch;
    final alive =
        _outs(m).entries.where((e) => e.value.sent.at >= limit).toList()
          ..sort((a, b) => a.value.sent.at.compareTo(b.value.sent.at));
    final kept = {
      for (final e in alive.skip(
        alive.length > adminOutMax ? alive.length - adminOutMax : 0,
      ))
        e.key,
    };
    final dead = [
      for (final k in m.keys)
        if (k.startsWith(adminOutPrefix) && !kept.contains(k)) k,
    ];
    for (final k in dead) {
      _removed.add(k);
      m.remove(k);
    }
    return dead.isNotEmpty;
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
    _wipes++;
    _gen++;
    _timer?.cancel();
    _timer = null;
    _cache = null;
    _loading = null;
    _removed.clear();
    _pending.clear();
    final clear = _store.clear();
    _clearing = clear.catchError((Object _) {}).whenComplete(() {
      _clearing = null;
    });
    await clear;
  }

  void dispose() => _timer?.cancel();

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(adminDraftDebounce, () => unawaited(flush()));
  }
}

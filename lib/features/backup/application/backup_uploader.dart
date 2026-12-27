import 'dart:async';
import 'dart:math' show Random, min;
import 'dart:typed_data';

import '../../../core/backup_log.dart';
import '../domain/backup.dart';
import '../domain/backup_server.dart';
import 'backup_start.dart';

/// Saves to the backup what this phone holds and the server's backup does not
/// yet have. Nothing is shown and nothing is logged: a failure waits and tries
/// again, and the marks on the phone say where to go on.
final class BackupUploader {
  BackupUploader({
    required BackupRemote remote,
    required this._source,
    required BackupKeyStore keys,
    required BackupCipher cipher,
    required this._person,
    this._debounce = const Duration(seconds: 3),
  }) : _remote = remote,
       _cipher = cipher,
       _starter = BackupStarter(remote, keys, cipher);

  final BackupRemote _remote;
  final BackupSource _source;
  final BackupCipher _cipher;
  final String? Function() _person;
  final Duration _debounce;
  final BackupStarter _starter;

  BackupTarget? _target;
  bool _canStart = false;
  int? _seen;
  BackupVersion? _broken;
  bool _running = false;
  bool _again = false;
  bool _disposed = false;
  bool _rekeyed = false;
  int _failures = 0;
  DateTime? _quietUntil;
  Timer? _timer;
  StreamSubscription<void>? _sub;
  // Rows that can never be saved as they are; forgotten with the process.
  // shortcut: one extra look per app start, a mark in the store if it shows.
  final Set<String> _never = {};
  final Map<String, int> _skipped = {};
  static bool _readFailureLogged = false;

  /// How many rows were left out, by reason. Numbers only.
  Map<String, int> get skipped => Map.unmodifiable(_skipped);

  // Rows that can never be saved, written to the store after their page.
  final List<({String message, String actor, String reason, String judged})>
  _forGood = [];
  // Extra put calls this pass spent on finding a row the server rejects.
  int _splits = 0;
  static const _maxSplits = 40;
  // The most content the row lock takes (51200 padded, 4 for the length).
  static const _maxContent = 51196;

  void _remember(BackupItem i, String reason) => _forGood.add((
    message: i.message,
    actor: i.actor,
    reason: reason,
    judged: i.judged,
  ));

  // Counted once per row, however often it is looked at again.
  void _skip(BackupItem i, String why) {
    if (_never.add(_keyOf(i))) _skipped[why] = (_skipped[why] ?? 0) + 1;
  }

  void listen() {
    _watch();
    poke();
  }

  // A watch that failed is dropped; the next run watches again.
  void _watch() {
    _sub ??= _source.changes().listen(
      (_) => poke(),
      onError: (Object _) {
        unawaited(_sub?.cancel());
        _sub = null;
        _backOff();
      },
    );
  }

  /// Run soon. [fresh] (back in the app, reconnected) forgets the wait after a
  /// failure.
  void poke({bool fresh = false}) {
    if (_disposed) return;
    if (fresh) {
      _quietUntil = null;
      _failures = 0;
    } else if (_timer?.isActive ?? false) {
      return;
    }
    final now = DateTime.now();
    final quiet = _quietUntil;
    final wait = quiet != null && quiet.isAfter(now)
        ? quiet.difference(now)
        : _debounce;
    _timer?.cancel();
    _timer = Timer(wait, () => unawaited(run()));
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _sub?.cancel();
  }

  Future<void> run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      _watch();
      do {
        _again = false;
        await _pass();
      } while (_again && !_disposed);
      _failures = 0;
      _quietUntil = null;
    } on BackupServerException catch (e) {
      if (e.error == BackupServerError.changed) _target = null;
      if (e.error == BackupServerError.limit) {
        // A refused start: one try a day. A full hour of rows: an hour.
        await _pause(
          _target == null
              ? const Duration(hours: 24)
              : const Duration(hours: 1),
        );
      }
      _backOff();
    } catch (_) {
      _backOff();
    } finally {
      _running = false;
    }
  }

  // 30 s doubling to 15 min, plus up to half again at random.
  void _backOff() {
    _failures++;
    final base = min(30 * (1 << min(_failures - 1, 5)), 900);
    final wait = Duration(seconds: base + Random().nextInt(base ~/ 2 + 1));
    _quietUntil = DateTime.now().add(wait);
    _timer?.cancel();
    if (!_disposed) _timer = Timer(wait, () => unawaited(run()));
  }

  Future<void> _pause(Duration d) async {
    try {
      await _source.pauseUntil(DateTime.now().add(d));
    } catch (_) {}
  }

  // A local read that fails is counted and tried again, never "nothing".
  Future<List<BackupItem>> _pending(
    BackupRowKind kind,
    String me,
    BackupItem? after,
  ) async {
    try {
      return await _source.pending(
        kind,
        me: me,
        version: _target?.version,
        after: after,
      );
    } catch (_) {
      _skipped['readFailed'] = (_skipped['readFailed'] ?? 0) + 1;
      if (!_readFailureLogged) {
        _readFailureLogged = true;
        logBackupReadFailed(kind.name);
      }
      rethrow;
    }
  }

  bool _gone(String me) => _disposed || _person() != me;

  String _keyOf(BackupItem i) =>
      '${i.kind.name}|${i.message}|${i.actor}|${i.hash}|${i.editedHere}';

  Future<void> _pass() async {
    final me = _person();
    if (me == null) return;
    final paused = await _source.pausedUntil();
    final now = DateTime.now();
    // A pause further out than a day means the clock was moved: ignored.
    if (paused != null &&
        now.isBefore(paused) &&
        paused.isBefore(now.add(const Duration(hours: 25)))) {
      return;
    }
    if (_target == null) {
      final f = await _starter.find(me, still: () => !_gone(me));
      _target = f.target;
      _canStart = f.canStart;
      _seen = f.seen;
      _broken = f.broken;
      if (_target == null && !_canStart) return;
    }
    _splits = 0;
    for (final kind in BackupRowKind.values) {
      BackupItem? after;
      while (true) {
        if (_gone(me)) return;
        final items = await _pending(kind, me, after);
        if (items.isEmpty) break;
        after = items.last;
        final ready = await _ready(me, items);
        if (ready.isNotEmpty) {
          // A new version only once there is something to put in it.
          if (_target == null) {
            if (_gone(me)) return;
            _target = await _starter.start(
              me,
              _seen,
              broken: _broken,
              still: () => !_gone(me),
            );
          }
          if (!await _send(me, ready)) return;
        }
        if (_forGood.isNotEmpty) {
          await _source.markSkipped([..._forGood]);
          _forGood.clear();
        }
        // Pause only after sending; a page with nothing to send just yields.
        await Future<void>.delayed(
          Duration(milliseconds: ready.isEmpty ? 0 : 250),
        );
      }
    }
  }

  /// The rows to send and the hash each one is bound to.
  Future<List<({BackupItem item, Uint8List hash, bool fetched})>> _ready(
    String me,
    List<BackupItem> items,
  ) async {
    final out = <({BackupItem item, Uint8List hash, bool fetched})>[];
    final older = <BackupItem>[];
    for (final i in items) {
      if (_never.contains(_keyOf(i))) continue;
      if (i.broken) {
        _skip(i, 'unreadable');
        continue;
      }
      final hash = i.hash;
      if (i.changed) {
        _skip(i, 'changed');
      } else if (hash != null) {
        // The hash noted with this very text, never one read back now: after a
        // lost edit answer the server says `stale`, so old text is not saved
        // as the new one.
        out.add((item: i, hash: _bytes(hash), fetched: false));
      } else if (i.kind != BackupRowKind.message) {
        _skip(i, 'noHash');
      } else {
        older.add(i);
      }
    }
    if (older.isNotEmpty) {
      final fetched = await _olderHashes(me, older);
      for (final i in older) {
        final h = fetched[i.message];
        if (h == null) {
          _skip(i, 'older');
        } else {
          out.add((item: i, hash: h, fetched: true));
        }
      }
    }
    return out;
  }

  // An own text may take the server's hash only when it was never edited on
  // either side.
  Future<Map<String, Uint8List>> _olderHashes(
    String me,
    List<BackupItem> items,
  ) async {
    final rows = await _remote.locked([for (final i in items) i.message]);
    final map = {for (final row in rows) row.id: row};
    final result = <String, Uint8List>{};
    for (final i in items) {
      final row = map[i.message];
      // Plain on the server: nothing to save, and not counted as left out.
      if (row != null && !row.deleted && row.ciphertext == null) {
        _never.add(_keyOf(i));
        // With a noted hash it is not remembered for good.
        if (i.hash == null) _remember(i, 'plain');
      }
      final text = row?.ciphertext;
      if (row == null || text == null) continue;
      if (row.sender != me || i.sender != me || row.chat != i.chat) continue;
      // A stale text with a noted hash is not remembered for good.
      if (i.hash == null && (row.edited || i.editedHere)) {
        _remember(i, 'edited');
      }
      if (row.edited || row.deleted || i.editedHere) continue;
      result[i.message] = await _cipher.textHash(text);
    }
    return result;
  }

  static Uint8List _bytes(String hex) => Uint8List.fromList([
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  static String _hex(Uint8List b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  BackupRowBinding _binding(String me, BackupItem i, Uint8List hash) =>
      BackupRowBinding(
        owner: me,
        version: _target!.version,
        chat: i.chat,
        message: i.message,
        sender: i.sender,
        kind: i.kind,
        actor: i.actor,
        hash: hash,
      );
  Future<bool> _send(
    String me,
    List<({BackupItem item, Uint8List hash, bool fetched})> ready,
  ) async {
    final batch =
        <({BackupItem item, Uint8List hash, bool fetched, Uint8List data})>[];
    var bytes = 0;
    for (final r in ready) {
      if (_gone(me)) return false;
      Uint8List data;
      try {
        data = await _cipher.lock(
          _target!.key,
          _binding(me, r.item, r.hash),
          r.item.content,
        );
      } on BackupException {
        if (r.item.content.length > _maxContent) _remember(r.item, 'tooBig');
        _skip(r.item, 'tooBig');
        continue;
      }
      // Well under the server's limits: 100 rows, 1 MiB locked bytes.
      if (batch.isNotEmpty &&
          (batch.length >= 50 || bytes + data.length > 700 * 1024)) {
        if (!await _putBatch(me, batch)) return false;
        batch.clear();
        bytes = 0;
      }
      batch.add((item: r.item, hash: r.hash, fetched: r.fetched, data: data));
      bytes += data.length;
      // The screen gets time between rows.
      await Future<void>.delayed(Duration.zero);
    }
    return batch.isEmpty || await _putBatch(me, batch);
  }

  // A deadlock (40P01): the same batch again, with growing random pauses.
  Future<List<BackupAnswer>> _put(List<BackupPutRow> rows) async {
    for (var n = 0; ; n++) {
      try {
        return await _remote.put(_target!.version, rows);
      } on BackupServerException catch (e) {
        if (e.error != BackupServerError.deadlock || n >= 4) rethrow;
        final step = 200 * (1 << n);
        await Future<void>.delayed(
          Duration(milliseconds: step + Random().nextInt(step)),
        );
      }
    }
  }

  Future<bool> _putBatch(
    String me,
    List<({BackupItem item, Uint8List hash, bool fetched, Uint8List data})>
    batch,
  ) async {
    if (_gone(me)) return false;
    final version = _target!.version;
    final List<BackupAnswer> answers;
    try {
      answers = await _put([
        for (final e in batch)
          BackupPutRow(
            message: e.item.message,
            kind: e.item.kind,
            actor: e.item.actor,
            hash: e.hash,
            data: e.data,
          ),
      ]);
    } on BackupServerException catch (e) {
      // Only "bad input": halve until the one refused row is alone.
      if (e.error != BackupServerError.badInput) rethrow;
      if (batch.length == 1) {
        _skip(batch.first.item, 'rejected');
        return true;
      }
      if (_splits >= _maxSplits) rethrow;
      _splits += 2;
      final half = batch.length ~/ 2;
      return await _putBatch(me, batch.sublist(0, half)) &&
          await _putBatch(me, batch.sublist(half));
    }
    // The server answers in its own order.
    final answerMap = {for (final a in answers) '${a.message}|${a.actor}': a};

    final saved = <({String message, String actor, String hash})>[];
    final exists = <({BackupItem item, Uint8List hash, bool fetched})>[];
    final stale = <({BackupItem item, Uint8List hash, bool fetched})>[];

    for (final e in batch) {
      final answer = answerMap['${e.item.message}|${e.item.actor}'];
      if (answer == null) continue;
      final row = (item: e.item, hash: e.hash, fetched: e.fetched);
      switch (answer.result) {
        case BackupPutResult.saved:
          saved.add((
            message: e.item.message,
            actor: e.item.actor,
            hash: _hex(e.hash),
          ));
        case BackupPutResult.exists:
          exists.add(row);
        case BackupPutResult.stale:
          if (e.item.kind == BackupRowKind.message &&
              e.item.sender == me &&
              !e.fetched) {
            stale.add(row);
          } else {
            _skip(e.item, 'stale');
          }
        case BackupPutResult.refused:
          _skip(e.item, 'refused');
      }
    }

    if (saved.isNotEmpty) await _source.markSaved(version, saved);

    // A stale own text goes once through the never-edited rule, else skipped.
    if (stale.isNotEmpty) {
      final hashes = await _olderHashes(me, [for (final e in stale) e.item]);
      final retry = <({BackupItem item, Uint8List hash, bool fetched})>[];
      for (final e in stale) {
        final h = hashes[e.item.message];
        if (h == null || _hex(h) == e.item.hash) {
          _skip(e.item, 'stale');
        } else {
          retry.add((item: e.item, hash: h, fetched: true));
        }
      }
      if (retry.isNotEmpty && !await _send(me, retry)) return false;
    }

    if (exists.isNotEmpty) return _checkExisting(me, exists);
    return true;
  }

  // The server says a copy is there that this phone did not note: fetch and
  // open it before it counts as saved.
  Future<bool> _checkExisting(
    String me,
    List<({BackupItem item, Uint8List hash, bool fetched})> exists,
  ) async {
    final version = _target!.version;
    final rows = await _remote.get(
      version,
      {for (final e in exists) e.item.message}.toList(),
    );
    final marks = <({String message, String actor, String hash})>[];

    for (final e in exists) {
      final row = rows
          .where((r) => r.message == e.item.message && r.actor == e.item.actor)
          .firstOrNull;
      if (row == null) continue;
      // A copy bound to another text is not this one, whatever it holds.
      if (!_bytesEqual(row.hash, e.hash)) {
        _skip(e.item, 'different');
        continue;
      }

      Uint8List plain;
      try {
        plain = await _cipher.open(
          _target!.key,
          _binding(me, e.item, row.hash),
          row.data,
        );
      } on BackupException {
        if (!_rekeyed) return _replaceVersion(me);
        // No second new version: leave this row, go on with the others.
        _skip(e.item, 'unreadable');
        continue;
      }

      if (_bytesEqual(plain, e.item.content)) {
        marks.add((
          message: e.item.message,
          actor: e.item.actor,
          hash: _hex(e.hash),
        ));
      } else {
        _skip(e.item, 'different');
      }
    }

    if (marks.isNotEmpty) await _source.markSaved(version, marks);
    return true;
  }

  // A saved copy does not open: a new version and everything again, at most
  // once per app run. A refusal is that once; any other failure is tried again.
  Future<bool> _replaceVersion(String me) async {
    if (_rekeyed || _gone(me)) return false;
    try {
      _target = await _starter.start(
        me,
        _target!.version,
        still: () => !_gone(me),
      );
    } on BackupServerException catch (e) {
      _rekeyed =
          e.error == BackupServerError.changed ||
          e.error == BackupServerError.limit;
      // A refused start: one try a day, which run() tells by the missing target.
      if (e.error == BackupServerError.limit) _target = null;
      rethrow;
    }
    _rekeyed = true;
    _again = true;
    return false;
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

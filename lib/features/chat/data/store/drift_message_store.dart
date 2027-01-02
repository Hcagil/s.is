import 'dart:async';
import 'dart:convert';
import 'dart:developer' show log;
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqlite3/sqlite3.dart' show Database, SqlError, SqliteException;

import '../../../../core/startup_marks.dart';
import '../../../../data/private_chat_list.dart';
import '../../domain/encrypted_message_repository.dart';
import '../../domain/busy_aware_store.dart';
import '../../domain/encrypted_reply.dart';
import '../../domain/message.dart';
import '../../domain/message_envelope.dart';
import '../../domain/message_store.dart';
import '../../domain/push_inbox_store.dart';
import '../../domain/vanished_store.dart';
import 'message_row_mapper.dart';
import 'store_database.dart';
import 'store_location.dart' show deleteOrphanStores;

/// The on-phone message store, one encrypted SQLite file; every method best-effort, never throws.
final class DriftMessageStore
    implements
        MessageStore,
        BusyAwareStore,
        RowRangeStore,
        PushInboxStore,
        ListedPrivateChats,
        VanishedPageStore,
        LeftoverStore {
  DriftMessageStore({
    required this.ownerId,
    required this._file,
    required this._key,
    required this._deleteKey,
    this.interceptor,
  });
  final String ownerId;
  final Future<File> Function() _file;
  final Future<String> Function() _key;
  final Future<void> Function() _deleteKey;
  final QueryInterceptor? interceptor;
  Future<StoreDatabase>? _db;
  bool _closed = false;

  /// Closed by [close], not emptied by an erase: a write must not look saved.
  bool _closedKeepsData = false;

  /// Paths of store files an erase could not delete: finished before the next open.
  static final _owedErase = <String>{};

  /// Bumped by every clear() in the process; an instance whose work began before a bump lost to that erase.
  static int _erasures = 0;
  static String? _prefetchedKey;
  static bool _keyTaken = false;

  /// The early open (see [warmOpen]): a database opened with the prefetched key before any owner is known; its path, key and the erase count it began under.
  static Future<StoreDatabase>? _early;
  static String? _earlyPath;
  static String? _earlyKey;
  static int _earlyErasures = 0;

  /// The result of warmOpen's preload read, the owner_id of the file it came from, and the erase count it began under. Taken once by [takePreloaded].
  static String? _preloadOwner;
  static Object? _preloadValue;
  static int _preloadErasures = 0;

  /// Test seam: forgets the prefetched key and the "first open ran" flag.
  @visibleForTesting
  static void resetPrefetchForTest() {
    _prefetchedKey = null;
    _keyTaken = false;
    unawaited(_discardEarly());
  }

  /// Cold start: reads the on-phone store key (read-only, via [read]) while Supabase starts, so the first open finds it in memory. Dropped if an erase happens meanwhile, if the first open already ran, or on any error or null.
  static Future<void> prefetchKey(Future<String?> Function() read) async {
    final erasuresAtStart = _erasures;
    try {
      final key = await read();
      StartupMarks.mark('store-key-prefetched');
      if (key != null && !_keyTaken && erasuresAtStart == _erasures) {
        _prefetchedKey = key;
      }
    } catch (_) {}
  }

  /// Cold start: opens the EXISTING store file with the prefetched key ahead of the first read, in parallel with Supabase, so the isolate, sqlite3mc and PRAGMAs are ready. It reads only the owner_id meta row (dropped, never returned) and never creates a file or a key: no prefetched key, a key already taken, or no file means nothing happens (the lazy open runs as before). An erase meanwhile drops it. The owner check still runs in [_create].
  ///
  /// With [preload] it also runs that read once on the opened database and keeps the result for [takePreloaded].
  static Future<void> warmOpen(
    Future<File> Function() file, {
    Future<Object?> Function(StoreDatabase db)? preload,
  }) async {
    final key = _prefetchedKey;
    if (key == null || _keyTaken || _early != null) return;
    final erasuresAtStart = _erasures;
    Future<StoreDatabase>? opening;
    try {
      final f = await file();
      if (!await f.exists() || _keyTaken || erasuresAtStart != _erasures) {
        return;
      }
      StartupMarks.mark('early-open-start');
      opening = _serial(f.path, () async {
        // An erase that began meanwhile wins: never create or re-create the file.
        if (erasuresAtStart != _erasures) throw const _ErasedWhileOpening();
        final db = StoreDatabase(
          _wrap(NativeDatabase.createInBackground(f, setup: _keyed(key)), null),
        );
        var ok = false;
        try {
          final owner = await (db.select(
            db.meta,
          )..where((t) => t.key.equals('owner_id'))).getSingleOrNull();
          if (preload != null && owner != null) {
            Object? value;
            try {
              value = await preload(db);
            } catch (_) {}
            _preloadOwner = owner.value;
            _preloadValue = value;
            _preloadErasures = erasuresAtStart;
          }
          ok = true;
          return db;
        } finally {
          if (!ok) await db.close();
        }
      });
      _early = opening;
      _earlyPath = f.path;
      _earlyKey = key;
      _earlyErasures = erasuresAtStart;
      await opening;
      StartupMarks.mark('early-open-end');
    } catch (_) {
      // Only this call's own open is dropped; a newer one stays.
      if (identical(_early, opening)) {
        _early = null;
        _earlyKey = null;
        _earlyPath = null;
      }
    }
  }

  /// The preload result of [warmOpen] if the file belongs to [ownerId] and no erase happened since; waits for the early open still running. Single use; null otherwise.
  static Future<Object?> takePreloaded(String ownerId) async {
    final pending = _early;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    final value = _preloadValue;
    final valid = _preloadOwner == ownerId && _preloadErasures == _erasures;
    _preloadValue = null;
    _preloadOwner = null;
    return valid ? value : null;
  }

  /// The early open, if it is still valid for [path] and [key] (no erase since it began); otherwise it is closed and null is returned. Single use.
  static Future<StoreDatabase?> _takeEarly(String path, String key) async {
    final pending = _early;
    if (pending == null) return null;
    _early = null;
    final StoreDatabase db;
    try {
      db = await pending;
    } catch (_) {
      return null;
    }
    final valid =
        _earlyPath == path && _earlyKey == key && _earlyErasures == _erasures;
    _earlyPath = null;
    _earlyKey = null;
    if (!valid) {
      await db.close();
      return null;
    }
    return db;
  }

  /// Drops the early open and its remembered path and key: the returned future completes once its database is closed (a failed open completes too).
  static Future<void> _discardEarly() {
    final pending = _early;
    _early = null;
    _preloadValue = null;
    _preloadOwner = null;
    _earlyKey = null;
    _earlyPath = null;
    if (pending == null) return Future<void>.value();
    return pending.then<void>((db) => db.close(), onError: (Object _) {});
  }

  /// Start without a session: nobody will take the early open, so close it and forget the prefetched key.
  static Future<void> dropEarly() {
    _prefetchedKey = null;
    return _discardEarly();
  }

  /// Per file path: opens in this process run one after another, so a new file's schema is created by one opener while the others wait (no create-vs-create race).
  static final _openGates = <String, Future<void>>{};

  static Future<T> _serial<T>(String path, Future<T> Function() job) {
    final prev = _openGates[path] ?? Future<void>.value();
    final run = prev.then((_) => job());
    final next = run.then<void>((_) {}, onError: (Object _) {});
    _openGates[path] = next;
    next.whenComplete(() {
      if (identical(_openGates[path], next)) _openGates.remove(path);
    });
    return run;
  }

  int? _seen;

  /// The process-wide erase count (every clear() on any instance raises it).
  @visibleForTesting
  int get erasures => _erasures;

  /// Operations running now (registered synchronously when they start).
  final _inflight = <Future<void>>{};

  /// The clear in progress or last finished; new work waits for it.
  Future<void>? _clearing;

  Future<StoreDatabase> _open() {
    final clearing = _clearing;
    if (clearing == null) return _openCached();
    return clearing.then((_) => _openCached());
  }

  /// The cached open; one that failed is forgotten so the next call tries again.
  Future<StoreDatabase> _openCached() {
    final opening = _db ??= _create();
    opening.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_db, opening)) _db = null;
      },
    );
    return opening;
  }

  /// Runs [body] on the open database for a sibling store (the chat list
  /// snapshot, the send queue); any failure returns [fallback], or throws [StoreWriteException] when [write] is true.
  Future<T> run<T>(
    T fallback,
    Future<T> Function(StoreDatabase db) body, {
    bool write = false,
  }) => _run(fallback, body, write: write);

  /// Runs [body] on the open database; any failure returns [fallback], except a [write] that fails after its retries (or cannot open the store), which throws [StoreWriteException] (no message: the SQL error can hold row data). A write after [close] throws it too; an erased or owner-less store still returns [fallback] for a write: that is on purpose.
  /// [retry] false = one try only, for a read that fixes what was here before a server question: a later try also sees what was saved since, and the answer would remove it. A failed one answers [fallback], so nothing is removed this time.
  Future<T> _run<T>(
    T fallback,
    Future<T> Function(StoreDatabase db) body, {
    bool write = false,
    bool retry = true,
    void Function(Object error)? onFail,
  }) async {
    if (_closed || ownerId.isEmpty) {
      if (write && _closedKeepsData) {
        throw const StoreWriteException('store closed');
      }
      return fallback;
    }
    var record = _BeginRecord();
    final opened = _open();
    final done = Completer<void>();
    _inflight.add(done.future);
    try {
      final db = await opened;
      StartupMarks.mark('run-open');
      if (_seen != _erasures) {
        // Another clear() erased the store since this instance opened: never serve or write on it.
        _closed = true;
        unawaited(close());
        return fallback;
      }
      // A write racing another connection can fail busy; the bodies are idempotent, so retry before giving up.
      for (var n = 0; ; n++) {
        try {
          record = _BeginRecord();
          return await runZoned(
            () => body(db),
            zoneValues: {_beginKey: record},
          );
        } catch (e) {
          if (!retry ||
              n >= 9 ||
              !(e is DriftRemoteException ||
                  e is DriftWrappedException ||
                  e is SqliteException)) {
            rethrow;
          }
          // Jitter: dozens of writers retrying on the same beat kept colliding and gave up, dropping their saves.
          final step = 25 * (n + 1);
          await Future<void>.delayed(
            Duration(milliseconds: step + math.Random().nextInt(step)),
          );
        }
      }
    } catch (e, st) {
      onFail?.call(e);
      // An erase that won against this write is on purpose, not a failure.
      if (write && e is! _ErasedWhileOpening) {
        Error.throwWithStackTrace(StoreWriteException(record.first ?? e), st);
      }
      return fallback;
    } finally {
      done.complete();
      _inflight.remove(done.future);
    }
  }

  /// [_run] for a write: a failure after the retries throws.
  Future<void> _write(Future<void> Function(StoreDatabase db) body) async {
    await _run<void>(null, body, write: true);
    _tellLeftover();
  }

  Future<List<Message>> _newestRows(
    StoreDatabase db,
    String conversationId,
    int limit,
  ) async {
    final rows =
        await (db.select(db.messages)
              ..where((t) => t.conversationId.equals(conversationId))
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(limit))
            .get();
    return [for (final r in rows.reversed) messageFromRow(r)];
  }

  @override
  Future<List<Message>> newest(String conversationId, {int limit = 50}) =>
      _run(const [], (db) => _newestRows(db, conversationId, limit));

  @override
  Future<List<Message>?> newestUnlessBusy(
    String conversationId, {
    int limit = 50,
  }) => runUnlessBusy<List<Message>>(
    const [],
    (db) => _newestRows(db, conversationId, limit),
  );

  /// [run] for a read, but null when the store stayed busy or locked through its retries, so it has not said what it holds.
  Future<T?> runUnlessBusy<T>(
    T fallback,
    Future<T> Function(StoreDatabase db) body,
  ) async {
    var busy = false;
    final value = await _run<T>(fallback, body, onFail: (e) => busy = _busy(e));
    return busy ? null : value;
  }

  @override
  Future<({Message? row, DateTime? from, DateTime? to})?> rowAndRange(
    String conversationId,
    String id,
  ) => _run<({Message? row, DateTime? from, DateTime? to})?>(
    null,
    (db) => db.transaction(() async {
      final row =
          await (db.select(db.messages)..where(
                (t) =>
                    t.id.equals(id) & t.conversationId.equals(conversationId),
              ))
              .getSingleOrNull();
      final held =
          await (db.select(db.syncStates)
                ..where((t) => t.conversationId.equals(conversationId)))
              .getSingleOrNull();
      final from = held?.contiguousFrom;
      final to = held?.newestAt;
      return (
        row: row == null ? null : messageFromRow(row),
        from: from == null ? null : DateTime.fromMicrosecondsSinceEpoch(from),
        to: to == null ? null : DateTime.fromMicrosecondsSinceEpoch(to),
      );
    }),
  );

  @override
  Future<List<Message>> older(
    String conversationId,
    DateTime before, {
    int limit = 50,
  }) => _run(const [], (db) async {
    final rows =
        await (db.select(db.messages)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.createdAt.isSmallerThanValue(
                      before.microsecondsSinceEpoch,
                    ),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(limit))
            .get();
    return [for (final r in rows.reversed) messageFromRow(r)];
  });

  @override
  Future<List<Message>> around(
    String conversationId,
    String messageId, {
    int each = 50,
  }) => _run(const [], (db) async {
    final centre =
        await (db.select(db.messages)..where(
              (t) =>
                  t.id.equals(messageId) &
                  t.conversationId.equals(conversationId),
            ))
            .getSingleOrNull();
    if (centre == null) return const [];
    final before =
        await (db.select(db.messages)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.createdAt.isSmallerThanValue(centre.createdAt),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(each))
            .get();
    final after =
        await (db.select(db.messages)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.createdAt.isBiggerThanValue(centre.createdAt),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
              ..limit(each))
            .get();
    return [
      for (final r in before.reversed) messageFromRow(r),
      messageFromRow(centre),
      for (final r in after) messageFromRow(r),
    ];
  });

  @override
  Future<Set<String>> upsertAll(
    List<Message> messages, {
    DeleteStamp? askedAt,
  }) => writePage(const [], messages, askedAt: askedAt);

  @override
  Future<Set<String>> writePage(
    List<Message> gone,
    List<Message> messages, {
    DeleteStamp? askedAt,
  }) async {
    // The delete marks as they were when the rows were asked for, else when this write began; kept across retries and both steps.
    Map<String, String>? seen = askedAt;
    Future<Map<String, String>> marksAtStart(StoreDatabase db) async {
      if (seen == null) {
        final keys = [
          for (final id in {for (final m in messages) m.conversationId})
            chatDeletedMetaKey(id),
        ];
        final rows = await (db.select(
          db.meta,
        )..where((x) => x.key.isIn(keys))).get();
        seen = {for (final r in rows) r.key: r.value};
      }
      return seen!;
    }

    final sent = [
      for (final m in messages)
        if (m.sentHash != null) m,
    ];
    final others = [
      for (final m in messages)
        if (m.sentHash == null) m,
    ];
    // Each kind keeps its own mark rule: the sent rows go first, so a mark that fails for a received row cannot take them along.
    if (sent.isNotEmpty &&
        others.any((m) => m.sealed != null && !isNotKnownSeal(m.sealed))) {
      return {
        ...await _upsert(const [], sent, marksAtStart, askedAt),
        ...await _upsert(
          gone,
          others,
          marksAtStart,
          askedAt,
        ).whenComplete(_tellLeftover),
      };
    }
    return _upsert(
      gone,
      messages,
      marksAtStart,
      askedAt,
    ).whenComplete(_tellLeftover);
  }

  Future<Set<String>> _upsert(
    List<Message> gone,
    List<Message> messages,
    Future<Map<String, String>> Function(StoreDatabase db) marksAtStart,
    DeleteStamp? askedAt,
  ) => _run<Set<String>>(const {}, (db) {
    Future<Set<String>> body() async {
      final seen = await marksAtStart(db);
      var stored = await _writable(db, messages);
      if (askedAt != null) {
        // Dropped before the insert, so a row the restarted chat already holds stays.
        final still = <MessagesCompanion>[];
        for (final c in stored) {
          if (!await _deletedSince(db, c.conversationId.value, askedAt)) {
            still.add(c);
          }
        }
        stored = still;
      }
      Future<void> rows() => db.batch((b) {
        for (final c in stored) {
          b.insert(db.messages, c, onConflict: _upsertClause(c));
        }
        // Check and write in one transaction: what was removed since _writable looked stays removed, and so does a chat deleted since this write began.
        for (final c in stored) {
          final chatKey = chatDeletedMetaKey(c.conversationId.value);
          b.deleteWhere(
            db.messages,
            (t) =>
                t.id.equals(c.id.value) &
                existsQuery(
                  db.select(db.meta)..where(
                    (x) =>
                        x.key.isIn([
                          '${vanishedMetaPrefix(c.conversationId.value)}${c.id.value}',
                          '$hiddenMetaPrefix${c.id.value}',
                        ]) |
                        (x.key.equals(chatKey) &
                            x.value.equals(seen[chatKey] ?? '').not()),
                  ),
                ),
          );
        }
      });
      final written = {for (final c in stored) c.id.value};
      final kept = [
        for (final m in messages)
          if (written.contains(m.id)) m,
      ];
      final marks = kept.any(
        (m) =>
            m.sentHash != null ||
            (m.sealed != null && !isNotKnownSeal(m.sealed)),
      );
      final hashes = [
        for (final m in messages)
          if (m.sentHash != null &&
              !isLockedPlaceholder(m.body) &&
              written.contains(m.id))
            BackupSentCompanion.insert(
              messageId: m.id,
              cipherHash: m.sentHash!,
              contentHash: backupContentHash(m),
            ),
      ];
      // Which of them are still there: what rows() took out again is not.
      Future<Set<String>> left() async {
        final there = await (db.select(
          db.messages,
        )..where((t) => t.id.isIn(written))).get();
        return {for (final r in there) r.id};
      }

      final greys = stored.any(
        (c) => c.deleted.present && c.deleted.value != null,
      );
      if (hashes.isEmpty && !marks && !greys && gone.isEmpty) {
        await rows();
        return left();
      }
      // The text, both hashes and the private mark are written in one transaction.
      return db.transaction(() async {
        // One note for every removed row of the page, so shared files are looked up once.
        await _oweGreyed(db, stored, [for (final m in gone) m.id]);
        for (final m in gone) {
          await _entomb(db, m.id, m.conversationId);
        }
        await rows();
        // What rows() took out again gets no hash and no private mark.
        final ids = await left();
        for (final h in hashes) {
          if (ids.contains(h.messageId.value)) {
            await db.into(db.backupSent).insertOnConflictUpdate(h);
          }
        }
        if (marks) {
          await _markPrivateChats(db, kept.where((m) => ids.contains(m.id)));
        }
        return ids;
      });
    }

    // With a stamp the check, the write and the answer are one transaction; without one nothing reads the answer.
    return askedAt == null ? body() : db.transaction(body);
  }, write: true);

  /// Marks the chats of private rows. Call inside the transaction that writes the rows, with the rows really written. A received row (real seal) is strict: a mark that fails stops the save. An own sent row (sentHash) is the sender's only readable copy: its mark is tried in a nested transaction, so a failure never stops the save.
  Future<void> _markPrivateChats(
    StoreDatabase db,
    Iterable<Message> rows,
  ) async {
    await _markEarliest(
      db,
      rows.where((m) => m.sealed != null && !isNotKnownSeal(m.sealed)),
    );
    final sent = rows.where((m) => m.sentHash != null);
    if (sent.isEmpty) return;
    try {
      await db.transaction(() => _markEarliest(db, sent));
    } catch (e) {
      log('private mark write failed: ${e.runtimeType}', name: 'sis.store');
    }
  }

  /// The earliest time stays: one read and one write per chat.
  Future<void> _markEarliest(StoreDatabase db, Iterable<Message> rows) async {
    final first = <String, int>{};
    for (final m in rows) {
      final at = m.createdAt.microsecondsSinceEpoch;
      final seen = first[m.conversationId];
      if (seen == null || at < seen) first[m.conversationId] = at;
    }
    for (final MapEntry(:key, :value) in first.entries) {
      final row = await (db.select(
        db.meta,
      )..where((m) => m.key.equals(heldMetaKey(key)))).getSingleOrNull();
      final old = row == null ? null : int.tryParse(row.value);
      if (old != null && old <= value) continue;
      await db
          .into(db.meta)
          .insertOnConflictUpdate(
            MetaCompanion.insert(
              key: heldMetaKey(key),
              value: value.toString(),
            ),
          );
    }
  }

  /// One ON CONFLICT clause for every write: a live row never replaces a deleted one, even when a deletion lands between a read and this write, nor an edited one with an older state of it; a deletion row always wins.
  DoUpdate<$MessagesTable, StoredMessageRow> _upsertClause(
    MessagesCompanion c,
  ) => DoUpdate<$MessagesTable, StoredMessageRow>(
    (_) => c,
    where: (old) {
      if (c.deleted.present && c.deleted.value != null) {
        return const Constant(true);
      }
      final at = c.editedAt.present ? c.editedAt.value : null;
      final sameOrOlder = at == null
          ? old.editedAt.isNull()
          : old.editedAt.isNull() | old.editedAt.isSmallerOrEqualValue(at);
      return old.deleted.isNull() & sameOrOlder;
    },
  );

  /// The companions to write: a row that only carries the locked placeholder is dropped when the stored row of that id already holds readable text, so a failed open or the echo of the member's own locked row never erases a plaintext.
  Future<List<MessagesCompanion>> _writable(
    StoreDatabase db,
    List<Message> messages,
  ) async {
    final out = <MessagesCompanion>[];
    for (final m in messages) {
      if (m.isPending) continue;
      final tombs =
          await (db.select(db.meta)..where(
                (t) => t.key.isIn([
                  '${vanishedMetaPrefix(m.conversationId)}${m.id}',
                  '$hiddenMetaPrefix${m.id}',
                ]),
              ))
              .get();
      if (tombs.isNotEmpty) continue; // vanished or removed: final here
      if (m.deletion == null && isLockedPlaceholder(m.body)) {
        final old = await (db.select(
          db.messages,
        )..where((t) => t.id.equals(m.id))).getSingleOrNull();
        // A placeholder never erases readable text (a deleted old row is refused by the upsert itself), and a "not known" one never replaces any stored row.
        final notKnown =
            m.sealed == notKnownSeal ||
            m.sealed == notKnownFreshSeal ||
            m.sealed == notKnownOutsideSeal;
        if (old != null && (notKnown || !isLockedPlaceholder(old.body))) {
          continue;
        }
      }
      var row = m;
      if (m.sealed == notKnownSeal && isLockedPlaceholder(m.body)) {
        // The range held before this write widens it (reconcilePage and extendOlder call here inside their transaction, ahead of the sync_states write).
        final held =
            await (db.select(db.syncStates)
                  ..where((t) => t.conversationId.equals(m.conversationId)))
                .getSingleOrNull();
        final from = held?.contiguousFrom;
        if (from == null || m.createdAt.microsecondsSinceEpoch < from) {
          row = m.withPlain(m.body, null, sealed: notKnownOutsideSeal);
        }
      }
      out.add(messageToCompanion(row));
    }
    return out;
  }

  /// An erase since this open began wins: remove the file and key it may have re-created.
  Future<Never> _lostToErase(File file) async {
    await _deleteFiles(file);
    try {
      await _deleteKey();
    } catch (_) {}
    throw const _ErasedWhileOpening();
  }

  /// The caller's interceptor (if any) first, then the recorder outside it, so the recorder sees the first error.
  static QueryExecutor _wrap(QueryExecutor e, QueryInterceptor? i) =>
      (i == null ? e : e.interceptWith(i)).interceptWith(_FirstBeginError());

  /// Whether an olm account is stored: true or false only when the read really
  /// ran, otherwise it throws (busy, broken, closed, erased, no owner).
  Future<bool> holdsKeys() async {
    final held = await _run<bool?>(null, (db) async {
      final account = db.select(db.meta)
        ..where((m) => m.key.equals('olm_account'));
      return await account.getSingleOrNull() != null;
    }, write: true);
    if (held == null) throw StateError('stored keys not known');
    return held;
  }

  Future<StoreDatabase> _create() async {
    final seen = _seen ??= _erasures;
    final file = await _file();
    await file.parent.create(recursive: true);
    final prefetched = _keyTaken ? null : _prefetchedKey;
    _keyTaken = true;
    _prefetchedKey = null;
    final key = prefetched ?? await _key();
    StartupMarks.mark('store-key');

    Future<StoreDatabase> attempt() async {
      // Nothing of the finished session is loaded: its erase is done first.
      if (_owedErase.contains(file.path)) {
        await _deleteFiles(file);
        if (await file.exists()) {
          throw const FileSystemException('store not erased');
        }
        _owedErase.remove(file.path);
      }
      StartupMarks.mark('store-spawn');
      // A store with its own interceptor opens a fresh executor: the early open has none.
      final db =
          (interceptor == null ? await _takeEarly(file.path, key) : null) ??
          StoreDatabase(
            _wrap(
              NativeDatabase.createInBackground(file, setup: _keyed(key)),
              interceptor,
            ),
          );
      var ok = false;
      try {
        final owner = await (db.select(
          db.meta,
        )..where((t) => t.key.equals('owner_id'))).getSingleOrNull();
        StartupMarks.mark('store-open');
        if (owner == null) {
          await db
              .into(db.meta)
              .insert(MetaCompanion.insert(key: 'owner_id', value: ownerId));
        } else if (owner.value != ownerId) {
          throw const _OtherOwner();
        }
        ok = true;
        return db;
      } finally {
        if (!ok) await db.close();
      }
    }

    StoreDatabase? opened;
    var reset = false;
    for (var tries = 0; opened == null; tries++) {
      try {
        opened = await _serial(file.path, attempt);
      } catch (e) {
        if (_unusable(e)) {
          // Wrong key, not a database, corrupt, or another owner: start again from nothing, once.
          if (reset) rethrow;
          reset = true;
          await _deleteFiles(file);
          // An erase that came meanwhile must not be answered by a new file.
          if (seen != _erasures) await _lostToErase(file);
        } else {
          // Busy, locked, or a racing opener got there first: a valid store is never deleted, retry.
          // Herd of openers retried in lockstep and gave up after ~750 ms, silently dropping their saves.
          if (tries >= 9) rethrow;
          final step = 50 * (tries + 1);
          await Future<void>.delayed(
            Duration(milliseconds: step + math.Random().nextInt(step)),
          );
        }
      }
    }
    final db = opened;
    if (seen != _erasures) {
      // A clear() ran while this was opening: the erase wins, remove what was just made.
      await db.close();
      await _lostToErase(file);
    }
    StartupMarks.mark('store-created');
    _listPrivateChats(db);
    return db;
  }

  /// Every chat with a held mark, for the notification code: once now and on every change. Ends when the database closes.
  void _listPrivateChats(StoreDatabase db) {
    final prefix = heldMetaKey('');
    // The chats only: a slot of a chat (groupHeldSlot and its like) has a second colon.
    final marks = db.select(db.meta)
      ..where((m) => m.key.like('$prefix%') & m.key.like('$prefix%:%').not());
    List<String> idsOf(List<StoredMetaRow> rows) =>
        [for (final r in rows) r.key.substring(prefix.length)]..sort();
    // A wipe that came after this store opened: its marks are written again.
    final wiped = privateChatsWiped
        .where((next) => next == ownerId)
        .listen(
          (_) => unawaited(
            marks
                .get()
                .then((r) => addPrivateChats(idsOf(r)))
                .catchError((_) {}),
          ),
        );
    marks
        .watch()
        .map(idsOf)
        .distinct((a, b) => a.join() == b.join())
        .listen(
          (ids) => unawaited(addPrivateChats(ids)),
          onError: (Object _) {},
          onDone: () => unawaited(wiped.cancel()),
        );
  }

  @override
  Future<bool> isListedPrivate(String conversationId) =>
      isPrivateChatListed(conversationId);

  @override
  Future<void> reconcilePage(
    String conversationId,
    List<Message> page, {
    required Set<String> asked,
    required bool reachedStart,
    DeleteStamp? askedAt,
  }) => _write(
    (db) => db.transaction(() async {
      if (askedAt != null && await _deletedSince(db, conversationId, askedAt)) {
        return;
      }
      final ids = [for (final m in page) m.id];
      // Held = the chat ever held a locked text: the page or a stored row is a placeholder, or its held meta mark is set.
      final held =
          page.any((m) => isLockedPlaceholder(m.body)) ||
          await (db.select(db.meta)
                    ..where((m) => m.key.equals(heldMetaKey(conversationId))))
                  .getSingleOrNull() !=
              null ||
          await (db.select(db.messages)
                    ..where(
                      (t) =>
                          t.conversationId.equals(conversationId) &
                          t.body.equals(lockedBodyPlaceholder),
                    )
                    ..limit(1))
                  .getSingleOrNull() !=
              null;
      final oldest = page.isEmpty
          ? null
          : page.first.createdAt.microsecondsSinceEpoch;
      final pageNewest = page.isEmpty
          ? null
          : page.last.createdAt.microsecondsSinceEpoch;
      // Stored rows the server no longer returns for the range this page covers (never newer than its pageNewest row); a held chat keeps its placeholders. Only rows stored when the page was asked for (asked) are deleted.
      Expression<bool> gone($MessagesTable t) {
        final stale =
            t.conversationId.equals(conversationId) &
            t.id.isNotIn(ids) &
            (held
                ? t.body.equals(lockedBodyPlaceholder).not()
                : const Constant(true));
        // An empty page covers no range: it deletes all only as the server's "chat is empty" (reachedStart).
        if (pageNewest == null) {
          return reachedStart ? stale : const Constant(false);
        }
        final upTo = stale & t.createdAt.isSmallerOrEqualValue(pageNewest);
        // A row at the same instant may be only cut off by the page, so keep it.
        return reachedStart
            ? upTo
            : upTo & t.createdAt.isBiggerThanValue(oldest!);
      }

      final staleRows = await (db.select(db.messages)..where(gone)).get();
      final toDelete = [
        for (final row in staleRows)
          if (asked.contains(row.id)) row.id,
      ];
      final writable = await _writable(db, page);
      await _oweGreyed(db, writable, toDelete);
      if (toDelete.isNotEmpty) {
        await (db.delete(db.messages)..where((t) => t.id.isIn(toDelete))).go();
      }
      for (final c in writable) {
        await db.into(db.messages).insert(c, onConflict: _upsertClause(c));
      }
      final written = {for (final c in writable) c.id.value};
      await _markPrivateChats(db, page.where((m) => written.contains(m.id)));
      if (oldest == null) {
        if (reachedStart && !held) {
          await db
              .into(db.syncStates)
              .insertOnConflictUpdate(
                SyncStatesCompanion.insert(
                  conversationId: conversationId,
                  complete: const Value(true),
                ),
              );
        }
        return;
      }
      final newest = page.last.createdAt.microsecondsSinceEpoch;
      final prev =
          await (db.select(db.syncStates)
                ..where((t) => t.conversationId.equals(conversationId)))
              .getSingleOrNull();
      // The old contiguous block still joins this page when it reaches up to the page's oldest row.
      final joined =
          prev != null &&
          prev.newestAt != null &&
          prev.contiguousFrom != null &&
          prev.newestAt! >= oldest;
      // A held chat never lifts contiguousFrom or completeness from a page the server may have cut short. A full page that does not reach the old block is not cut short: rows are missing in between, so the stored block starts at this page.
      final apart = !joined && !reachedStart;
      final from = held
          ? (prev?.contiguousFrom == null || apart
                ? oldest
                : math.min(prev!.contiguousFrom!, oldest))
          : (reachedStart
                ? oldest
                : (joined ? math.min(prev.contiguousFrom!, oldest) : oldest));
      final complete = held
          ? (!apart && (prev?.complete ?? false))
          : (reachedStart || (joined && prev.complete));
      await db
          .into(db.syncStates)
          .insertOnConflictUpdate(
            SyncStatesCompanion.insert(
              conversationId: conversationId,
              newestAt: Value(newest),
              contiguousFrom: Value(from),
              complete: Value(complete),
            ),
          );
    }),
  );

  /// Older page from the background fill: lowers contiguousFrom only.
  @override
  Future<void> extendOlder(
    String conversationId,
    List<Message> page, {
    required bool reachedStart,
    DeleteStamp? askedAt,
  }) => _write(
    (db) => db.transaction(() async {
      if (askedAt != null && await _deletedSince(db, conversationId, askedAt)) {
        return;
      }
      final prev =
          await (db.select(db.syncStates)
                ..where((t) => t.conversationId.equals(conversationId)))
              .getSingleOrNull();
      if (prev == null) return;
      final writable = await _writable(db, page);
      await _oweGreyed(db, writable);
      for (final c in writable) {
        await db.into(db.messages).insert(c, onConflict: _upsertClause(c));
      }
      final ids = {for (final c in writable) c.id.value};
      await _markPrivateChats(db, page.where((m) => ids.contains(m.id)));
      if (page.isEmpty) {
        if (reachedStart) {
          await db
              .into(db.syncStates)
              .insertOnConflictUpdate(
                SyncStatesCompanion.insert(
                  conversationId: conversationId,
                  complete: const Value(true),
                ),
              );
        }
        return;
      }
      final oldest = page.first.createdAt.microsecondsSinceEpoch;
      final from = prev.contiguousFrom == null
          ? oldest
          : math.min(prev.contiguousFrom!, oldest);
      await db
          .into(db.syncStates)
          .insertOnConflictUpdate(
            SyncStatesCompanion.insert(
              conversationId: conversationId,
              newestAt: Value(prev.newestAt),
              contiguousFrom: Value(from),
              complete: Value(reachedStart || prev.complete),
            ),
          );
    }),
  );

  @override
  Future<StoredSync?> syncState(String conversationId) =>
      _run<StoredSync?>(null, (db) async {
        final r =
            await (db.select(db.syncStates)
                  ..where((t) => t.conversationId.equals(conversationId)))
                .getSingleOrNull();
        if (r == null) return null;
        DateTime? at(int? v) =>
            v == null ? null : DateTime.fromMicrosecondsSinceEpoch(v);
        return StoredSync(
          newestAt: at(r.newestAt),
          contiguousFrom: at(r.contiguousFrom),
          complete: r.complete,
        );
      });

  @override
  Future<void> remove(String messageId) => _write(
    (db) => db.transaction(() async {
      await _oweRows(db, (t) => t.id.equals(messageId));
      await (db.delete(db.messages)..where((t) => t.id.equals(messageId))).go();
      // A withdrawn message must not come back from the notification's copy.
      await (db.delete(
        db.pushInbox,
      )..where((t) => t.messageId.equals(messageId))).go();
      // Nor from a page asked before the removal: the id is never written again.
      await db
          .into(db.meta)
          .insertOnConflictUpdate(
            MetaCompanion.insert(key: '$hiddenMetaPrefix$messageId', value: ''),
          );
    }),
  );

  Future<bool> _deletedSince(
    StoreDatabase db,
    String conversationId,
    DeleteStamp askedAt,
  ) async {
    final key = chatDeletedMetaKey(conversationId);
    final row = await (db.select(
      db.meta,
    )..where((m) => m.key.equals(key))).getSingleOrNull();
    return row?.value != askedAt[key];
  }

  @override
  Future<void> deleteConversation(String conversationId) => _write(
    (db) => db.transaction(() async {
      final owed = await _owedBy(
        db,
        await (db.select(
          db.messages,
        )..where((t) => t.conversationId.equals(conversationId))).get(),
      );
      await db.customUpdate(
        'DELETE FROM reaction_plains WHERE message_id IN (SELECT id FROM messages WHERE conversation_id = ?)',
        variables: [Variable.withString(conversationId)],
        updates: {db.reactionPlains},
      );
      await (db.delete(
        db.readMarks,
      )..where((t) => t.conversationId.equals(conversationId))).go();
      await (db.delete(
        db.messages,
      )..where((t) => t.conversationId.equals(conversationId))).go();
      await (db.delete(
        db.syncStates,
      )..where((t) => t.conversationId.equals(conversationId))).go();
      await (db.delete(
        db.conversations,
      )..where((t) => t.id.equals(conversationId))).go();
      await (db.delete(
        db.pushInbox,
      )..where((t) => t.conversationId.equals(conversationId))).go();
      await (db.delete(
            db.meta,
          )..where((t) => t.key.like('${vanishedMetaPrefix(conversationId)}%')))
          .go();
      // A page write that began before this, or asked before it, leaves this chat out. The value is a counter, only ever compared for equality.
      final key = chatDeletedMetaKey(conversationId);
      final old = await (db.select(
        db.meta,
      )..where((m) => m.key.equals(key))).getSingleOrNull();
      final n = old == null ? 0 : int.tryParse(old.value);
      await db
          .into(db.meta)
          .insertOnConflictUpdate(
            MetaCompanion.insert(
              key: key,
              // Not a number: longer each time, so never a value seen before.
              value: n == null ? '${old!.value}+' : '${n + 1}',
            ),
          );
      if (owed != null) {
        await db
            .into(db.meta)
            .insertOnConflictUpdate(
              MetaCompanion.insert(
                key:
                    '$_owedPrefix$conversationId:${n ?? DateTime.now().microsecondsSinceEpoch}',
                value: jsonEncode(owed),
              ),
            );
      }
    }),
  );

  /// What deleted chats still have to be erased outside the database, by mark key.
  @override
  Future<Map<String, ChatLeftover>> leftovers() =>
      _run<Map<String, ChatLeftover>>(const {}, (db) async {
        final rows = await (db.select(
          db.meta,
        )..where((m) => m.key.like('$_owedPrefix%'))).get();
        final result = <String, ChatLeftover>{};
        for (final row in rows) {
          try {
            final m = jsonDecode(row.value) as Map<String, dynamic>;
            result[row.key] = (
              messageIds: List<String>.from(m['ids'] as List),
              cachePaths: List<String>.from(m['paths'] as List),
            );
          } catch (e) {
            log('erase note skipped: ${e.runtimeType}', name: 'sis.store');
          }
        }
        return result;
      });

  /// The mark is done with.
  @override
  Future<void> leftoverErased(String key) => _write((db) async {
    await (db.delete(db.meta)..where((m) => m.key.equals(key))).go();
  });

  /// Keeps the note [key] with only what is [left]; a note already gone stays gone.
  @override
  Future<void> leftoverKept(String key, ChatLeftover left) {
    final kept = {'ids': left.messageIds, 'paths': left.cachePaths};
    return _write((db) async {
      await (db.update(db.meta)..where((m) => m.key.equals(key))).write(
        MetaCompanion(value: Value(jsonEncode(kept))),
      );
    });
  }

  /// Set by the one who erases; called after a write that left a new note.
  @override
  void Function()? onLeftover;

  bool _newNote = false;

  void _tellLeftover() {
    if (!_newNote) return;
    _newNote = false;
    onLeftover?.call();
  }

  /// Notes the files of [removed] rows and of live rows about to be replaced by deleted ones, all at once.
  Future<void> _oweGreyed(
    StoreDatabase db,
    List<MessagesCompanion> incoming, [
    Iterable<String> removed = const [],
  ]) async {
    final ids = [
      ...removed,
      for (final c in incoming)
        if (c.deleted.present && c.deleted.value != null) c.id.value,
    ];
    if (ids.isNotEmpty) await _oweRows(db, (t) => t.id.isIn(ids));
  }

  static const _owedPrefix = 'erase:';

  /// What only the removed rows [mine] own outside the database; null when nothing. Every removal asks here.
  Future<Map<String, List<String>>?> _owedBy(
    StoreDatabase db,
    List<StoredMessageRow> mine,
  ) async {
    // A waiting message is still sent: its files stay.
    final queued = {
      for (final r in await db.select(db.sendQueueRows).get()) r.id,
    };
    final mineIds = {for (final r in mine) r.id};
    final ids = [
      for (final r in mine)
        if (!queued.contains(r.id)) r.id,
    ];
    Iterable<String> pathsOf(StoredMessageRow r) sync* {
      if (r.extra == null) return;
      final Object? x;
      try {
        x = jsonDecode(r.extra!);
      } on FormatException {
        return;
      }
      if (x is! Map) return;
      final ap = x['ap'];
      // The small copy and the thumbnail are cached beside the file.
      if (ap is String) yield* [ap, '$ap.s', '$ap.t'];
      final lp = x['lp'];
      if (lp is Map && lp['image'] is String) yield lp['image'] as String;
    }

    final paths = {for (final r in mine) ...pathsOf(r)};
    if (paths.isNotEmpty) {
      // A file another chat's message still uses stays.
      final others =
          await (db.select(db.messages)..where(
                (t) => t.extra.like('%"ap":%') | t.extra.like('%"image":%'),
              ))
              .get();
      for (final r in others) {
        if (!mineIds.contains(r.id)) paths.removeAll(pathsOf(r));
      }
    }
    return ids.isEmpty && paths.isEmpty
        ? null
        : {'ids': ids, 'paths': paths.toList()};
  }

  /// Writes the erase note [name] for [mine]; call inside the transaction that removes them.
  Future<void> _owe(
    StoreDatabase db,
    List<StoredMessageRow> mine,
    String name,
  ) async {
    final owed = await _owedBy(db, mine);
    if (owed == null) return;
    await db
        .into(db.meta)
        .insertOnConflictUpdate(
          MetaCompanion.insert(
            key: '$_owedPrefix$name',
            value: jsonEncode(owed),
          ),
        );
    _newNote = true;
  }

  /// Before single messages matching [which] are removed or greyed: notes their files.
  Future<void> _oweRows(
    StoreDatabase db,
    Expression<bool> Function($MessagesTable t) which,
  ) async {
    final rows = await (db.select(
      db.messages,
    )..where((t) => which(t) & t.deleted.isNull() & t.extra.isNotNull())).get();
    if (rows.isNotEmpty) {
      await _owe(db, rows, '${rows.first.conversationId}:${rows.first.id}');
    }
  }

  @override
  Future<void> markVanished(String messageId, String conversationId) => _write(
    (db) => db.transaction(() async {
      await _oweRows(db, (t) => t.id.equals(messageId));
      await _entomb(db, messageId, conversationId);
    }),
  );

  /// Removes the row and its notification copy and keeps only the ids. Call inside a transaction.
  Future<void> _entomb(
    StoreDatabase db,
    String messageId,
    String conversationId,
  ) async {
    await (db.delete(db.messages)..where((t) => t.id.equals(messageId))).go();
    await (db.delete(
      db.pushInbox,
    )..where((t) => t.messageId.equals(messageId))).go();
    // Only the ids are kept: the chat id and the message id in the key, nothing in the value.
    await db
        .into(db.meta)
        .insertOnConflictUpdate(
          MetaCompanion.insert(
            key: '${vanishedMetaPrefix(conversationId)}$messageId',
            value: '',
          ),
        );
  }

  @override
  Future<Set<String>> vanishedIds(String conversationId) =>
      _run<Set<String>>(const {}, (db) async {
        final prefix = vanishedMetaPrefix(conversationId);
        final rows = await (db.select(
          db.meta,
        )..where((t) => t.key.like('$prefix%'))).get();
        return {for (final r in rows) r.key.substring(prefix.length)};
      });

  @override
  Future<List<Message>> search(
    String query, {
    String? conversationId,
    int limit = 100,
  }) async {
    if (!isSearchable(query)) return const [];
    // A quoted FTS5 phrase: the trigram index matches it anywhere inside a word.
    final phrase = '"${foldSearch(query.trim()).replaceAll('"', '""')}"';
    return _run<List<Message>>(const [], (db) async {
      final rows = await db
          .customSelect(
            'SELECT m.* FROM messages_fts f JOIN messages m ON m.rowid = f.rowid '
            'WHERE messages_fts MATCH ? AND m.deleted IS NULL'
            '${conversationId == null ? '' : ' AND m.conversation_id = ?'} '
            'ORDER BY m.created_at DESC LIMIT ?',
            variables: [
              Variable.withString(phrase),
              if (conversationId != null) Variable.withString(conversationId),
              Variable.withInt(limit),
            ],
            readsFrom: {db.messages},
          )
          .get();
      return [for (final r in rows) messageFromRow(db.messages.map(r.data))];
    });
  }

  @override
  Future<List<Message>> pushInbox() => _run(const [], readPushInbox);

  @override
  Future<void> sweepPushInbox(DateTime before) => _run<void>(null, (db) async {
    await (db.delete(db.pushInbox)..where(
          (t) => t.receivedAt.isSmallerThanValue(before.microsecondsSinceEpoch),
        ))
        .go();
  });

  /// Waits for the work already running before closing, so no transaction is
  /// abandoned in the database isolate; work started later waits for the clear.
  @override
  Future<void> clear() {
    _erasures++;
    _prefetchedKey = null;
    final earlyClosed = _discardEarly();
    _closed = true;
    _closedKeepsData = false;
    final running = _inflight.toList();
    final pending = _db;
    _db = null;
    final previous = _clearing;
    return _clearing = _clearOnce(previous, running, pending, earlyClosed);
  }

  Future<void> _clearOnce(
    Future<void>? previous,
    List<Future<void>> running,
    Future<StoreDatabase>? pending,
    Future<void> earlyClosed,
  ) async {
    if (previous != null) {
      await previous;
      // A database opened while the earlier clear ran is closed too.
      running = _inflight.toList();
      pending = _db;
      _db = null;
    }
    await Future.wait(running);
    try {
      if (pending != null) await (await pending).close();
    } catch (_) {}
    // Never delete a file the early open may still hold or re-create.
    try {
      await earlyClosed;
    } catch (_) {}
    try {
      final file = await _file();
      await _deleteFiles(file);
      await deleteOrphanStores(file);
      if (await file.exists()) _owedErase.add(file.path);
    } catch (_) {}
    try {
      await _deleteKey();
    } catch (_) {}
  }

  /// Closes this instance (user changed): waits for running work, closes the database, deletes nothing.
  Future<void> close() async {
    if (!_closed) _closedKeepsData = true;
    _closed = true;
    final pending = _db;
    _db = null;
    await Future.wait(_inflight.toList());
    try {
      if (pending != null) await (await pending).close();
    } catch (_) {}
  }

  /// A file in the database's folder: what is written there outlives an erase of the database.
  Future<File> besideStore(String name) async =>
      File('${(await _file()).parent.path}/$name');

  @override
  Future<DeleteStamp> deleteStamp() => _run<DeleteStamp>(
    const {},
    (db) async {
      final rows = await (db.select(
        db.meta,
      )..where((m) => m.key.like('${chatDeletedMetaKey('')}%'))).get();
      return {for (final r in rows) r.key: r.value};
    },
    write: true,
    retry: false,
  ); // write: a failed read throws, never "nothing deleted"; no retry, so a busy store does not hold the server request back

  @override
  Future<ChangeCursor?> cursor() => _run<ChangeCursor?>(null, (db) async {
    final row = await (db.select(
      db.meta,
    )..where((t) => t.key.equals('change_cursor'))).getSingleOrNull();
    if (row == null) return null;
    final value = row.value;
    final i = value.indexOf('|');
    if (i < 0) return null;
    // An unreadable number is "no position": throwing would fail every pass.
    final a = int.tryParse(value.substring(0, i));
    if (a == null) return null;
    final b = value.substring(i + 1);
    return ChangeCursor(DateTime.fromMicrosecondsSinceEpoch(a), b);
  }, write: true); // write: a failed read throws, never "no position"

  @override
  Future<Set<String>> messageIds(String conversationId) =>
      _run<Set<String>>(const {}, (db) async {
        final q = db.selectOnly(db.messages)
          ..addColumns([db.messages.id])
          ..where(db.messages.conversationId.equals(conversationId));
        return {for (final r in await q.get()) r.read(db.messages.id)!};
      }, retry: false);

  @override
  Future<Set<String>> conversationIds() => _run<Set<String>>(const {}, (
    db,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT conversation_id AS id FROM messages '
          'UNION SELECT conversation_id FROM sync_state '
          'UNION SELECT id FROM conversations '
          'UNION SELECT conversation_id FROM drafts',
          readsFrom: {db.messages, db.syncStates, db.conversations, db.drafts},
        )
        .get();
    return {for (final r in rows) r.read<String>('id')};
  }, retry: false);

  @override
  Future<void> saveCursor(ChangeCursor c) => _write((db) async {
    await db
        .into(db.meta)
        .insertOnConflictUpdate(
          MetaCompanion.insert(
            key: 'change_cursor',
            value: '${c.updatedAt.microsecondsSinceEpoch}|${c.id}',
          ),
        );
  });
}

/// A plain SQLite would ignore PRAGMA key and store everything unencrypted,
/// so refuse to run without the cipher build.
void Function(Database) _keyed(String key) {
  return (raw) {
    raw.execute("PRAGMA key = \"x'$key'\";");
    // A second connection (the future iOS notification extension) waits for a
    // lock instead of failing at once.
    raw.execute('PRAGMA busy_timeout = 5000;');
    // Android only: WAL lets reads run while the sync writes. Not on iOS, where a held -shm lock in the App Group can get a suspended app killed (security decision, t_0f04c69ee7).
    if (Platform.isAndroid) raw.execute('PRAGMA journal_mode = WAL;');
    if (raw.select('PRAGMA cipher;').isEmpty) {
      throw StateError('SQLite3 Multiple Ciphers is not loaded');
    }
  };
}

/// Another owner's store (we threw it ourselves).
final class _OtherOwner implements Exception {
  const _OtherOwner();
}

/// True when the file itself cannot be used, so it may be deleted: another owner, SQLITE_NOTADB (26, wrong key
/// or not a database) or SQLITE_CORRUPT (11). Anything else (busy, locked, constraint) is a passing failure.
/// Drift's background isolate may wrap the SqliteException, so look through the wrappers.
/// The meta key of the time a chat first held a locked text.
String heldMetaKey(String conversationId) => 'held:$conversationId';

/// The meta key prefix of the vanished-message tombstones of a chat (key = prefix + message id).
String vanishedMetaPrefix(String conversationId) => 'vanished:$conversationId:';

/// Meta key that changes each time the chat is deleted from this phone.
String chatDeletedMetaKey(String conversationId) =>
    'chat_deleted:$conversationId';

/// The meta key prefix of ids removed from this phone (delete for me).
const hiddenMetaPrefix = 'hidden:';

bool _unusable(Object e) {
  if (e is _OtherOwner) return true;
  if (e is DriftRemoteException) return _unusable(e.remoteCause);
  if (e is DriftWrappedException && e.cause != null) return _unusable(e.cause!);
  return e is SqliteException &&
      (e.resultCode == SqlError.SQLITE_NOTADB ||
          e.resultCode == SqlError.SQLITE_CORRUPT);
}

/// The message a notification saved; null when its content cannot be read (the app opens the message itself then).
Message? _savedMessage(StoredPushInboxRow r) {
  final row = Message(
    id: r.messageId,
    conversationId: r.conversationId,
    senderId: r.senderId,
    body: r.body,
    createdAt: DateTime.fromMicrosecondsSinceEpoch(r.receivedAt),
  );
  if (r.content == null) return row;
  return decodeEnvelope(r.content!, r.messageId)?.on(row);
}

/// SQLITE_BUSY (5) or SQLITE_LOCKED (6): another holds the file for now; it passes.
bool _busy(Object e) {
  if (e is DriftRemoteException) return _busy(e.remoteCause);
  if (e is DriftWrappedException && e.cause != null) return _busy(e.cause!);
  return e is SqliteException &&
      (e.resultCode == SqlError.SQLITE_BUSY ||
          e.resultCode == SqlError.SQLITE_LOCKED);
}

/// Reads the notification-saved rows, oldest first. Shared by [DriftMessageStore.pushInbox] and the chat list snapshot's combined read.
Future<List<Message>> readPushInbox(StoreDatabase db) async {
  final rows = await (db.select(
    db.pushInbox,
  )..orderBy([(t) => OrderingTerm.asc(t.receivedAt)])).get();
  return [for (final r in rows) ?_savedMessage(r)];
}

/// An erase since an open began won against it (see [DriftMessageStore._lostToErase]).
final class _ErasedWhileOpening implements Exception {
  const _ErasedWhileOpening();
}

Future<void> _deleteFiles(File file) async {
  for (final path in [
    file.path,
    '${file.path}-wal',
    '${file.path}-shm',
    '${file.path}-journal',
  ]) {
    try {
      await File(path).delete();
    } catch (_) {
      // Already gone.
    }
  }
}

/// Zone key of the per-write [_BeginRecord] that [_run] sets around each body try.
final _beginKey = Object();

/// The first error a failed transaction start threw inside one write.
final class _BeginRecord {
  Object? first;
}

/// Records the first failed transaction start into the write's own [_BeginRecord] (found through the zone), so a later rollback error cannot replace it and concurrent writes cannot mix.
final class _FirstBeginError extends QueryInterceptor {
  @override
  Future<bool> ensureOpen(
    QueryExecutor executor,
    QueryExecutorUser user,
  ) async {
    try {
      return await super.ensureOpen(executor, user);
    } catch (e) {
      final record = Zone.current[_beginKey];
      if (executor is TransactionExecutor && record is _BeginRecord) {
        record.first ??= e;
      }
      rethrow;
    }
  }
}

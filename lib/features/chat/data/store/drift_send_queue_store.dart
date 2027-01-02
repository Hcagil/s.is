import 'dart:convert';
import 'dart:developer' show log;
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../domain/send_queue_store.dart';
import 'drift_message_store.dart';
import 'store_database.dart';

/// [SendQueueStore] in the encrypted on-phone store (table send_queue): per member, never synced.
final class DriftSendQueueStore
    implements SendQueueStore, QueuedCiphertexts, QueuedLosses {
  /// Creates the store.
  DriftSendQueueStore(this._store);

  final DriftMessageStore _store;

  @override
  Future<List<QueuedRecord>> load(String userId) {
    return _store.run<List<QueuedRecord>>(const [], (db) async {
      final own = await _ownFolders();
      await _eraseNoted(own);
      final rows =
          await (db.select(db.sendQueueRows)
                ..where((r) => r.userId.equals(userId))
                ..orderBy([(r) => OrderingTerm.asc(r.position)]))
              .get();

      final List<QueuedRecord> result = [];
      for (final row in rows) {
        final records = decodeQueue(_rerooted(row.record, own ?? const []));
        for (final r in records) {
          if (_there(r, own)) {
            result.add(r);
          }
        }
      }

      return result;
      // write: a failed read throws instead of looking like "nothing saved".
    }, write: true);
  }

  /// With the app folders unknown, a file whose own folder is gone too may only have moved: thrown, never "lost".
  static bool _there(QueuedRecord r, List<String>? own) {
    if (_present(r)) return true;
    final p = r.file?.path ?? r.video?.path ?? r.photo?.file.path;
    if (own == null && p != null && !File(p).parent.existsSync()) {
      throw StateError('app folders unknown');
    }
    return false;
  }

  static bool _present(QueuedRecord r) {
    final f = r.file;
    if (f != null) return File(f.path).existsSync();
    final v = r.video;
    if (v != null) return File(v.path).existsSync();
    final p = r.photo;
    if (p != null) return File(p.file.path).existsSync();
    return r.body.isNotEmpty ||
        r.stickerId != null ||
        r.albumId != null ||
        r.location != null;
  }

  @override
  Future<void> save(String userId, List<QueuedRecord> records) {
    return _store.run<void>(
      null,
      (db) => db.transaction(() async {
        // Read existing rows into a map by id.
        final existing = <String, StoredSendQueueRow>{};
        final rows = await (db.select(
          db.sendQueueRows,
        )..where((r) => r.userId.equals(userId))).get();
        for (final row in rows) {
          existing[row.id] = row;
        }

        // Delete all rows for this user.
        await (db.delete(
          db.sendQueueRows,
        )..where((r) => r.userId.equals(userId))).go();

        // Insert new rows.
        for (int i = 0; i < records.length; i++) {
          final r = records[i];
          final old = existing[r.id];
          await db
              .into(db.sendQueueRows)
              .insert(
                SendQueueRowsCompanion.insert(
                  userId: userId,
                  id: r.id,
                  position: i,
                  record: encodeQueue([r]),
                  ciphertext: Value(old?.ciphertext),
                  olmType: Value(old?.olmType),
                  lockedFor: Value(old?.lockedFor),
                ),
              );
          // First write of a text from the box: it leaves the unsent text, what was typed behind it stays.
          if (r.fromBox && old == null) await _leaveDraft(db, userId, r);
        }
      }),
      write: true,
    );
  }

  static Future<void> _leaveDraft(
    StoreDatabase db,
    String userId,
    QueuedRecord r,
  ) async {
    final query = db.select(db.drafts);
    query.where(
      (t) =>
          t.userId.equals(userId) & t.conversationId.equals(r.conversationId),
    );
    final draft = await query.getSingleOrNull();
    if (draft == null) return;
    final sent = draft.body == r.body;
    if (!sent && !draft.body.startsWith('${r.body}\n')) return;
    final rest = sent ? '' : draft.body.substring(r.body.length + 1);
    if (rest.isEmpty && draft.replyTo == null) {
      await db.delete(db.drafts).delete(draft);
    } else {
      await db.update(db.drafts).replace(draft.copyWith(body: rest));
    }
  }

  @override
  Future<Set<String>> takeLost(String userId) {
    return _store.run<Set<String>>(const {}, (db) async {
      final own = await _ownFolders();
      final rows = await (db.select(
        db.sendQueueRows,
      )..where((r) => r.userId.equals(userId))).get();
      final chats = <String>{};
      for (final row in rows) {
        for (final r in decodeQueue(_rerooted(row.record, own ?? const []))) {
          if (_there(r, own)) continue;
          final gone = db.delete(db.sendQueueRows);
          gone.where((t) => t.userId.equals(userId) & t.id.equals(row.id));
          await gone.go();
          chats.add(r.conversationId);
        }
      }
      return chats;
    }, write: true);
  }

  @override
  Future<void> clear() {
    return _store.run<void>(null, (db) async {
      final own = await _ownFolders();
      final paths = <String>[];
      for (final row in await db.select(db.sendQueueRows).get()) {
        for (final r in decodeQueue(_rerooted(row.record, own ?? const []))) {
          paths.addAll(
            [
              r.file?.path,
              r.file?.thumbPath,
              r.video?.path,
              r.video?.thumbPath,
              r.photo?.file.path,
            ].nonNulls,
          );
        }
      }
      if (own == null) {
        // Which files are the app's own cannot be told now: noted beside the database, finished at the next start.
        if (paths.isNotEmpty) {
          try {
            final note = await _store.besideStore(_noteName);
            await _writeNote(note, [...await _noted(note), ...paths]);
          } catch (e) {
            // The rows go all the same: the next member must not find them.
            log(
              'sign-out note not written: ${e.runtimeType}',
              name: 'sis.store',
            );
          }
        }
      } else {
        for (final p in paths) {
          await _deleteOwn(own, p);
        }
      }
      await db.delete(db.sendQueueRows).go();
      // write: an emptying that failed, or on a closed store, throws. With no
      // account or an erased store it returns silently: never proof that the line is empty.
    }, write: true);
  }

  static const _noteName = 'queue_erase.json';

  /// The paths in the note; empty when it is missing or broken.
  static Future<List<String>> _noted(File note) async {
    try {
      if (!await note.exists()) return const [];
      return (jsonDecode(await note.readAsString()) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  /// Written aside, then renamed: a kill never leaves half a note.
  static Future<void> _writeNote(File note, List<String> paths) async {
    final part = File('${note.path}.part');
    await part.writeAsString(jsonEncode(paths), flush: true);
    await part.rename(note.path);
  }

  /// Files outside the app's own folders are the member's own and are never deleted.
  static Future<void> _deleteOwn(List<String> own, String p) async {
    // Normalised, and a real folder boundary: neither "<app>/../DCIM/x" nor "<app>-gallery/x" counts as inside the app's folders.
    final clean = path.normalize(p);
    if (!own.any((d) => path.isWithin(d, clean))) return;
    try {
      await File(clean).delete();
    } catch (_) {}
  }

  Future<void> _eraseNoted(List<String>? own) async {
    if (own == null) return;
    try {
      final note = await _store.besideStore(_noteName);
      // Left by a kill while writing: clear-text paths nothing reads.
      final part = File('${note.path}.part');
      if (await part.exists()) await part.delete();
      if (!await note.exists()) return;
      final left = <String>[];
      for (final p in await _noted(note)) {
        final at = _rerootOne(p, own);
        await _deleteOwn(own, at);
        if (await File(at).exists() &&
            own.any((d) => path.isWithin(d, path.normalize(at)))) {
          left.add(p);
        }
      }
      if (left.isEmpty) {
        await note.delete();
      } else {
        await _writeNote(note, left);
      }
    } catch (_) {} // the note stays for the next start
  }

  static Future<List<String>?> _ownFolders() async {
    try {
      return [
        (await getTemporaryDirectory()).path,
        (await getApplicationSupportDirectory()).path,
        (await getApplicationDocumentsDirectory()).path,
      ];
    } catch (_) {
      return null;
    }
  }

  /// The saved row with its file paths as they are on the phone now.
  static String _rerooted(String json, List<String> own) {
    try {
      final data = jsonDecode(json);
      if (data is List) {
        for (final item in data) {
          if (item is Map) {
            for (final key in ['file', 'video', 'photo']) {
              final m = item[key];
              if (m is Map) {
                for (final k in ['path', 'thumbPath']) {
                  final p = m[k];
                  if (p is String) m[k] = _rerootOne(p, own);
                }
              }
            }
          }
        }
      }
      return jsonEncode(data);
    } catch (_) {
      return json;
    }
  }

  // An app update can move the app's folders: find the saved file under today's ones.
  static String _rerootOne(String p, List<String> own) {
    if (File(p).existsSync()) return p;
    final parts = path.split(p);
    for (final d in own) {
      final i = parts.lastIndexOf(path.basename(d));
      if (i < 0 || i >= parts.length - 1) continue;
      final candidate = path.joinAll([d, ...parts.sublist(i + 1)]);
      if (File(candidate).existsSync()) return candidate;
    }
    return p;
  }

  /// Updates the ciphertext and olmType for a queued send.
  /// Returns true if exactly one row was updated.
  Future<bool> setCiphertext(
    String userId,
    String id,
    String ciphertext,
    int olmType,
  ) {
    return _store.run(false, (db) async {
      final count =
          await (db.update(
            db.sendQueueRows,
          )..where((r) => r.userId.equals(userId) & r.id.equals(id))).write(
            SendQueueRowsCompanion(
              ciphertext: Value(ciphertext),
              olmType: Value(olmType),
            ),
          );
      return count == 1;
    });
  }

  /// Returns the ciphertext and olmType for a queued send, if both are set.
  @override
  Future<QueuedCiphertext?> ciphertextOf(String userId, String id) async {
    // Wrapped, so "none saved" and "the read did not run" stay apart.
    final read = await _store.run<(QueuedCiphertext?,)?>(null, (db) async {
      final row =
          await (db.select(db.sendQueueRows)
                ..where((r) => r.userId.equals(userId) & r.id.equals(id)))
              .getSingleOrNull();

      if (row?.ciphertext != null && row?.olmType != null) {
        return (
          QueuedCiphertext(
            row!.ciphertext!,
            row.olmType!,
            lockedFor: row.lockedFor,
          ),
        );
      }
      return (null,);
    });
    if (read == null) throw StateError('saved ciphertext not read');
    return read.$1;
  }
}

import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/failure.dart';
import '../../../data/crypto/rust/api/megolm.dart';
import '../../../data/crypto/rust/api/olm.dart' show olmVerify;
import '../../../data/crypto/rust_ready.dart';
import '../../chat/data/store/drift_message_store.dart';
import '../../chat/data/store/store_database.dart';
import '../domain/group_engine.dart';
import '../domain/key_directory.dart';
import '../domain/key_engine.dart';
import '../domain/session_engine.dart';

/// Where the sending session of one group and one received session are kept, in the store's meta table (the notification reads the second kind too).
String groupOutMetaKey(String conversationId) => 'group_out:$conversationId';
String groupInMetaKey(String sessionId) => 'group_in:$sessionId';

/// Megolm sessions (vodozemac) in the encrypted on-phone store.
final class DriftGroupEngine implements GroupEngine {
  DriftGroupEngine({
    required this._store,
    required this._accounts,
    required this._pickleKey,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final DriftMessageStore _store;
  final SessionKeyEngine _accounts;
  final PickleKeyStore _pickleKey;
  final DateTime Function() _now;

  Future<Result<T>> _tx<T>(
    Future<Result<T>> Function(StoreDatabase db, List<int> key) body,
  ) async {
    final List<int> key;
    try {
      await ensureRustLib();
      key = await _pickleKey.loadOrCreate();
    } catch (_) {
      return Err<T>(const SessionStoreFailure());
    }
    return _store.run<Result<T>>(Err<T>(const SessionStoreFailure()), (
      db,
    ) async {
      try {
        return await db.transaction(() => body(db, key));
      } on MisplacedPlaintext {
        return Err<T>(const UnreadableMessageFailure());
      }
    });
  }

  Future<Map<String, dynamic>?> _read(StoreDatabase db, String at) async {
    final row = await (db.select(
      db.meta,
    )..where((m) => m.key.equals(at))).getSingleOrNull();
    return row == null ? null : jsonDecode(row.value) as Map<String, dynamic>;
  }

  Future<void> _write(
    StoreDatabase db,
    String at,
    Map<String, Object?> value,
  ) => db
      .into(db.meta)
      .insertOnConflictUpdate(
        MetaCompanion.insert(key: at, value: jsonEncode(value)),
      );

  static Map<String, String> _phones(Map<String, dynamic>? of) =>
      (of?['to'] as Map<String, dynamic>? ?? const {}).cast<String, String>();

  GroupSending _sending(
    Map<String, dynamic> out,
    GroupOutbound session,
    Map<String, dynamic>? own,
  ) => GroupSending(
    sessionId: out['s'] as String,
    signature: out['sig'] as String,
    madeAt: DateTime.fromMillisecondsSinceEpoch(out['at'] as int),
    sent: session.index(),
    handed: _phones(own),
    announced: out['ok'] == true,
  );

  @override
  Future<Result<GroupSending?>> sending(String conversationId) => _tx((
    db,
    key,
  ) async {
    final out = await _read(db, groupOutMetaKey(conversationId));
    if (out == null) return const Ok(null);
    final GroupOutbound session;
    try {
      session = GroupOutbound.fromPickle(pickle: out['p'] as String, key: key);
    } catch (_) {
      return const Ok(null); // unreadable: a new one takes its place
    }
    final own = await _read(db, groupInMetaKey(out['s'] as String));
    return Ok(_sending(out, session, own));
  });

  @override
  Future<Result<GroupSending>> start(String conversationId, String me) =>
      _tx((db, key) async {
        final row = await (db.select(
          db.meta,
        )..where((m) => m.key.equals('olm_account'))).getSingleOrNull();
        if (row == null) return const Err(SessionStoreFailure());
        final SessionAccount account;
        try {
          account = await _accounts.restoreSessionAccount(row.value, key);
        } on KeyEngineException {
          return const Err(SessionStoreFailure());
        }
        final session = GroupOutbound();
        final id = session.sessionId();
        final out = {
          's': id,
          'p': session.pickle(key: key),
          'sig': account.sign(groupSessionStatement(me, conversationId, id)),
          'at': _now().millisecondsSinceEpoch,
          'ok': false,
        };
        await _write(db, groupOutMetaKey(conversationId), out);
        // Kept from its first message on, to hand it to members who join later.
        await _write(db, groupInMetaKey(id), {
          'c': conversationId,
          'u': me,
          'k': account.signingKey,
          'sig': out['sig'],
          'p': session.inbound().pickle(key: key),
          'to': const <String, String>{},
        });
        return Ok(_sending(out, session, null));
      });

  @override
  Future<Result<void>> handedOut(
    String sessionId,
    Map<String, String> phones,
  ) => _tx((db, key) async {
    final own = await _read(db, groupInMetaKey(sessionId));
    if (own == null) return const Err(SessionStoreFailure());
    // Of another member's session only that it was handed on is not kept.
    if (own['to'] == null) return const Ok(null);
    await _write(db, groupInMetaKey(sessionId), {
      ...own,
      'to': {..._phones(own), ...phones},
    });
    final at = groupOutMetaKey(own['c'] as String);
    final out = await _read(db, at);
    if (out != null && out['s'] == sessionId && out['ok'] != true) {
      await _write(db, at, {...out, 'ok': true});
    }
    return const Ok(null);
  });

  @override
  Future<Result<LockedText>> lock(
    String conversationId,
    String sessionId,
    String plaintext, {
    QueueTarget? queue,
  }) => _tx((db, key) async {
    final at = groupOutMetaKey(conversationId);
    final out = await _read(db, at);
    if (out == null || out['s'] != sessionId || out['ok'] != true) {
      return const Err(SessionPendingFailure());
    }
    final GroupOutbound session;
    try {
      session = GroupOutbound.fromPickle(pickle: out['p'] as String, key: key);
    } catch (_) {
      return const Err(SessionPendingFailure());
    }
    final sealed = base64.encode(
      session.encrypt(plaintext: utf8.encode(plaintext)),
    );
    final text = '$sessionId:$sealed';
    await _write(db, at, {...out, 'p': session.pickle(key: key)});
    if (queue != null) {
      await (db.update(db.sendQueueRows)..where(
            (r) => r.userId.equals(queue.userId) & r.id.equals(queue.queueId),
          ))
          .write(
            SendQueueRowsCompanion(
              ciphertext: Value(text),
              olmType: const Value(groupOlmType),
              lockedFor: const Value(null),
            ),
          );
    }
    return Ok(
      LockedText(ciphertext: text, olmType: groupOlmType, sessionId: sessionId),
    );
  });

  GroupInbound? _inbound(Map<String, dynamic> of, List<int> key) {
    try {
      return GroupInbound.fromPickle(pickle: of['p'] as String, key: key);
    } catch (_) {
      return null;
    }
  }

  static List<int>? _bytes(String ciphertext) {
    final at = ciphertext.indexOf(':');
    if (at < 0) return null;
    try {
      return base64.decode(ciphertext.substring(at + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<Result<String?>> keyFrom(String sessionId, String? fromMessage) =>
      _tx((db, key) async {
        final of = await _read(db, groupInMetaKey(sessionId));
        final session = of == null ? null : _inbound(of, key);
        if (session == null) return const Ok(null);
        if (fromMessage != null) {
          final bytes = groupSessionOf(fromMessage) == sessionId
              ? _bytes(fromMessage)
              : null;
          if (bytes == null) return const Ok(null);
          try {
            // Only from a real message of this session: a made-up one could ask for an earlier start.
            final index = session.decrypt(message: bytes).index;
            return Ok(session.exportAt(index: index));
          } catch (_) {
            return const Ok(null);
          }
        }
        final out = await _read(db, groupOutMetaKey(of!['c'] as String));
        if (out == null || out['s'] != sessionId) return const Ok(null);
        final sending = GroupOutbound.fromPickle(
          pickle: out['p'] as String,
          key: key,
        );
        return Ok(session.exportAt(index: sending.index()));
      });

  Future<T?> _held<T>(
    String sessionId,
    T? Function(Map<String, dynamic> of) read,
  ) => _store.run<T?>(null, (db) async {
    final of = await _read(db, groupInMetaKey(sessionId));
    return of == null ? null : read(of);
  });

  @override
  Future<Map<String, String>?> handedTo(String sessionId) =>
      _held(sessionId, (of) => of['to'] == null ? null : _phones(of));

  @override
  Future<({String senderId, String conversationId, String signingKey})?>
  makerOf(String sessionId) => _held(
    sessionId,
    (of) => (
      senderId: of['u'] as String,
      conversationId: of['c'] as String,
      signingKey: of['k'] as String,
    ),
  );

  @override
  Future<Result<void>> keep(GroupKey key) => _tx((db, pickleKey) async {
    const bad = Err<void>(UnreadableMessageFailure());
    GroupInbound session;
    try {
      olmVerify(
        signingKey: key.signingKey,
        message: groupSessionStatement(
          key.senderId,
          key.conversationId,
          key.sessionId,
        ),
        signature: key.signature,
      );
      session = GroupInbound.import_(exported: key.key);
    } catch (_) {
      return bad;
    }
    if (session.sessionId() != key.sessionId) return bad;
    final at = groupInMetaKey(key.sessionId);
    final of = await _read(db, at);
    if (of != null) {
      if (of['c'] != key.conversationId || of['u'] != key.senderId) return bad;
      final held = _inbound(of, pickleKey);
      if (held != null) {
        final best = held.merged(other: session);
        if (best == null) return bad;
        session = best;
      }
    }
    await _write(db, at, {
      ...?of,
      'c': key.conversationId,
      'u': key.senderId,
      'k': key.signingKey,
      'sig': key.signature,
      'p': session.pickle(key: pickleKey),
    });
    return const Ok(null);
  });

  @override
  Future<Result<String>> open({
    required String conversationId,
    required String senderId,
    required String ciphertext,
    PlaintextSave? save,
  }) => _tx((db, key) async {
    const bad = Err<String>(UnreadableMessageFailure());
    final id = groupSessionOf(ciphertext);
    final bytes = _bytes(ciphertext);
    if (id == null || bytes == null) return bad;
    final of = await _read(db, groupInMetaKey(id));
    if (of == null) return const Err(SessionPendingFailure());
    if (of['c'] != conversationId || of['u'] != senderId) return bad;
    final session = _inbound(of, key);
    if (session == null) return const Err(SessionPendingFailure());
    final String text;
    try {
      if (groupMessageIndex(message: bytes) < session.firstIndex()) {
        return const Err(SessionPendingFailure());
      }
      text = utf8.decode(session.decrypt(message: bytes).plaintext);
    } catch (_) {
      return bad;
    }
    await save?.writer?.call(text);
    return Ok(text);
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/security_code_store.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/message.dart';
import '../domain/message_envelope.dart';
import '../domain/message_opener.dart';
import '../domain/message_store.dart';
import 'chat_controllers.dart';
import 'open_queue.dart';
import 'peer_key_cache.dart';
import 'security_code_controller.dart';

/// The locked rows this phone is still trying to open (waiting for a session). A locked row not in this list could not be opened for good; the screens say "opening" or "could not be opened" by it.
final openingMessagesProvider =
    NotifierProvider<OpeningMessages, List<Message>>(OpeningMessages.new);

class OpeningMessages extends Notifier<List<Message>> {
  @override
  List<Message> build() => const [];

  void set(List<Message> rows) => state = rows;
}

/// The one step that opens locked texts read from the server; main gives it to the chat repository.
final messageOpenerProvider = Provider<MessageOpener>((ref) {
  final opener = StoreMessageOpener(
    me: () => ref.read(currentUserIdProvider),
    engine: () => ref.read(sessionEngineProvider),
    store: () {
      try {
        return ref.read(messageStoreProvider);
      } catch (_) {
        return null;
      }
    },
    peerKey: (id) =>
        ref.read(keyDirectoryControllerProvider.notifier).identityVerified(id),
    memory: () => ref.read(cipherChatMemoryProvider),
    queue: ref.read(openQueueProvider),
    cache: ref.read(peerKeyCacheProvider),
    onOpening: (rows) => ref.read(openingMessagesProvider.notifier).set(rows),
  );
  ref.onDispose(opener.dispose);
  ref.listen(currentUserIdProvider, (_, _) => opener.reset());
  return opener;
});

CipherChatMemory? _noMemory() => null;

/// Opens locked texts one after the other (all peers on one queue), once each, and keeps the plaintext in the on-phone store.
class StoreMessageOpener implements MessageOpener, UnwrittenMarks {
  StoreMessageOpener({
    required this._me,
    required this._engine,
    required this._store,
    required this._peerKey,
    CipherChatMemory? Function()? memory,
    OpenQueue? queue,
    this._cache,
    this._onOpening,
  }) : _memory = memory ?? _noMemory,
       _queue = queue ?? OpenQueue();

  final String? Function() _me;
  final SessionEngine? Function() _engine;
  final MessageStore? Function() _store;
  final Future<Result<ClaimedKeys?>> Function(String userId) _peerKey;
  final CipherChatMemory? Function() _memory;
  final OpenQueue _queue;
  final PeerKeyCache? _cache;
  final void Function(List<Message>)? _onOpening;

  final _reopened = StreamController<Message>.broadcast();
  final Map<String, Message> _done = {};
  final Map<String, Message> _pending = {};
  Timer? _timer;
  int _tries = 0;
  bool _disposed = false;
  static const _retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  // Plain rows shut only because the store could not say whether their chat is private: asked again until it can.
  final Map<String, ({Message row, bool fresh})> _unsure = {};
  // Chats whose private mark did not get written yet, with the time of the earliest locked text.
  final Map<String, DateTime> _unmarked = {};
  static const _firstAsk = Duration(milliseconds: 250);
  static const _longestAsk = Duration(seconds: 60);
  Timer? _askTimer;
  Duration _askPause = _firstAsk;
  bool _asking = false;
  // The member whose rows and marks are waiting (see [_claim]).
  String? _askFor;

  @override
  Stream<Message> get reopened => _reopened.stream;

  // shortcut: ids stay for the opener's life (a hidden message never comes back); bounded by the user's own hides.
  final Set<String> _forgotten = {};

  @override
  void forget(String id) {
    _forgotten.add(id);
    _pending.remove(id);
    _unsure.remove(id);
    _publish();
  }

  /// Tells the screens which rows are still being opened.
  void _publish() {
    if (_disposed) return;
    _onOpening?.call([
      ..._pending.values,
      for (final u in _unsure.values) u.row,
    ]);
  }

  @override
  bool unwritten(String conversationId) =>
      _me() == _askFor && _unmarked.containsKey(conversationId);

  /// Called before what waits is added or used: it is [_askFor]'s, so another member (or none) drops it, unopened.
  void _claim() {
    if (_askFor != null && _me() != _askFor) {
      _pending.clear();
      _unsure.clear();
      _unmarked.clear();
      _publish();
    }
    _askFor = _me();
  }

  /// Closes the [reopened] stream.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _askTimer?.cancel();
    unawaited(_reopened.close());
  }

  /// Forgets everything kept for the previous member (waiting rows, opened copies, hidden ids, the retry timer).
  void reset() {
    _timer?.cancel();
    _timer = null;
    _tries = 0;
    _pending.clear();
    _askTimer?.cancel();
    _askTimer = null;
    _askPause = _firstAsk;
    _unsure.clear();
    _unmarked.clear();
    _askFor = null;
    _publish();
    _done.clear();
    _forgotten.clear();
    _cache?.clear();
  }

  /// A row that waited is now readable: the open chat is told, as no other read replaces its placeholder there.
  void _tell(Message m) {
    if (!isLockedPlaceholder(m.body) && !_reopened.isClosed) _reopened.add(m);
  }

  Future<T> _serial<T>(Future<T> Function() job) => _queue.run(job);

  bool _locked(Message m) =>
      m.ciphertext != null && m.olmType != null && m.deletion == null;

  /// Only one of ciphertext / olmType is set: a forged row, never real text.
  bool _half(Message m) =>
      (m.ciphertext == null) != (m.olmType == null) && m.deletion == null;

  @override
  Future<List<Message>> open(List<Message> rows, {bool fresh = false}) {
    final memory = _memory();
    final me = _me();
    // Signed out or switched since the rows arrived (none yet at arrival is no switch).
    bool other() => me != null && _me() != me;
    // Deleted while waiting: there is nothing left to ask about or to send.
    var dropped = false;
    for (final m in rows) {
      if (m.deletion != null && _unsure.remove(m.id) != null) dropped = true;
    }
    if (dropped) _publish();
    if (rows.every((m) => !_locked(m) && !_half(m)) &&
        (memory == null || !rows.any(_plainSuspect))) {
      return Future.value(rows);
    }
    return _serial<List<Message>>(() async {
      // Another member signed in before this turn came: nothing of theirs is touched.
      if (other()) return _shutAll(rows, fresh, ask: false);
      // A real open restarts the backoff: the old (maybe 5-minute) timer is replaced by a 5 s one.
      _timer?.cancel();
      _timer = null;
      _tries = 0;
      if (_pending.isNotEmpty) _schedule();
      final out = List<Message>.of(rows);
      for (var i = 0; i < rows.length; i++) {
        if (_half(rows[i])) {
          out[i] = rows[i].withPlain(lockedBodyPlaceholder, null);
        }
      }
      await _markHeld(rows, memory);
      final keys = <String, Result<ClaimedKeys?>>{};
      // Oldest first, so a pre-key message makes its session before the normal ones behind it.
      final order =
          [
            for (var i = 0; i < rows.length; i++)
              if (_locked(rows[i])) i,
          ]..sort((a, b) {
            final c = rows[a].createdAt.compareTo(rows[b].createdAt);
            return c != 0 ? c : a.compareTo(b);
          });
      final inBatch = {for (final i in order) rows[i].id};
      final preKeyPeers = <String>{};
      for (final i in order) {
        if (other()) return _shutAll(rows, fresh, ask: false);
        // A pre-key message may drop the peer's old sessions: rows of that peer still waiting open with them first.
        if (rows[i].olmType == 0) {
          try {
            await _retryPending(rows[i].senderId, inBatch);
          } catch (_) {}
        }
        final waited = _pending.containsKey(rows[i].id);
        try {
          out[i] = await _openOne(rows[i], keys, me);
        } catch (_) {
          out[i] = rows[i].withPlain(lockedBodyPlaceholder, null);
        }
        if (other()) return _shutAll(rows, fresh, ask: false);
        if (waited &&
            out[i].deletion == null &&
            _opened(out[i], rows[i]) &&
            !_forgotten.contains(rows[i].id)) {
          _pending.remove(rows[i].id);
          _publish();
          _tell(out[i]);
        }
        if (rows[i].olmType == 0 && !isLockedPlaceholder(out[i].body)) {
          preKeyPeers.add(rows[i].senderId);
        }
      }
      // A pre-key message opened: rows that waited for that peer's session may open now.
      for (final peer in preKeyPeers) {
        try {
          await _retryPending(peer, inBatch);
        } catch (_) {}
      }
      if (other()) return _shutAll(rows, fresh, ask: false);
      final judged = await _guardPlain(out, rows, memory, fresh, me);
      // Another member signed in while the plain rows were judged.
      return other() ? _shutAll(rows, fresh, ask: false) : judged;
    }).catchError((_) {
      final out = _shutAll(rows, fresh, ask: !other(), memory: memory);
      _publish();
      _askLater();
      return out;
    });
  }

  /// [rows] with every locked, half or (with [memory], or for another member) suspect plain text shut.
  List<Message> _shutAll(
    List<Message> rows,
    bool fresh, {
    required bool ask,
    CipherChatMemory? memory,
  }) => [
    for (final m in rows)
      _locked(m) || _half(m)
          ? m.withPlain(lockedBodyPlaceholder, null)
          : (memory != null || !ask) && _plainSuspect(m)
          ? _notKnown(m, fresh, ask: ask)
          : m,
  ];

  /// A plain text from someone else: no ciphertext, no attachment, not deleted, and not a kind the server allows plain in an encrypted chat (poll, contact, location, sticker, album card, admin note).
  bool _plainSuspect(Message m) =>
      m.ciphertext == null &&
      m.olmType == null &&
      m.deletion == null &&
      !m.hasAttachment &&
      !m.poll &&
      !m.contact &&
      m.location == null &&
      !m.albumCard &&
      m.stickerId == null &&
      m.adminMsg == null &&
      m.body.isNotEmpty &&
      !isLockedPlaceholder(m.body) &&
      m.senderId != _me();

  /// Remembers per chat when it first held a locked text.
  Future<void> _markHeld(List<Message> rows, CipherChatMemory? memory) async {
    if (memory == null) return;
    final me = _me();
    for (final m in rows) {
      // Another member signed in: neither written nor kept for them.
      if (_me() != me) return;
      if (!_locked(m)) continue;
      try {
        await memory.markHeld(m.conversationId, m.createdAt);
      } catch (_) {
        if (_me() != me) return;
        // Not written: the chat counts as held from memory and the write is tried again.
        _claim();
        final at = _unmarked[m.conversationId];
        if (at == null || m.createdAt.isBefore(at)) {
          _unmarked[m.conversationId] = m.createdAt;
          // A new unwritten mark is tried again soon, whatever pause was reached.
          _askPause = _firstAsk;
          _askTimer?.cancel();
          _askTimer = null;
          _askLater();
        }
      }
    }
  }

  /// A plain text created after its chat first held a locked text is not trusted: it gets the locked look (a server could slip a plain text under a person's name).
  Future<List<Message>> _guardPlain(
    List<Message> out,
    List<Message> rows,
    CipherChatMemory? memory,
    bool fresh,
    String? me,
  ) async {
    if (memory == null) return out;
    final asked = <String, Future<DateTime?>>{};
    var changed = false;
    for (var i = 0; i < rows.length; i++) {
      final m = rows[i];
      if (!_plainSuspect(m)) continue;
      // Once it arrived fresh it stays fresh, also when it is read again later.
      final arrived = fresh || (_unsure[m.id]?.fresh ?? false);
      var judged = await _judge(m, arrived, memory, asked);
      // Another member signed in during the wait: not told to them.
      if (me != null && _me() != me) judged = null;
      if (judged != null) {
        out[i] = judged;
        if (_unsure.remove(m.id) != null) {
          changed = true;
          _tell(judged);
        }
      } else {
        // Another member signed in during the wait: shut, and not asked again.
        out[i] = _notKnown(m, arrived, ask: me == null || _me() == me);
        changed = true;
      }
    }
    if (changed) _publish();
    _askLater();
    return out;
  }

  /// The placeholder for a plain text that cannot be judged now; with [ask] it is asked again (see [_askLater]).
  Message _notKnown(Message m, bool fresh, {required bool ask}) {
    if (ask) {
      // A new row is asked soon again, whatever pause was reached.
      if (!_unsure.containsKey(m.id)) {
        _askPause = _firstAsk;
        _askTimer?.cancel();
        _askTimer = null;
      }
      _claim();
      _unsure[m.id] = (row: m, fresh: fresh);
    }
    return m.withPlain(
      lockedBodyPlaceholder,
      null,
      sealed: fresh ? notKnownFreshSeal : notKnownSeal,
    );
  }

  /// When [chat] first held a locked text, marks not written yet included.
  Future<DateTime?> _heldFrom(String chat, CipherChatMemory memory) async {
    // Read before the store is asked: a mark written meanwhile leaves [_unmarked].
    final before = _unmarked[chat];
    var first = await memory.heldSince(chat);
    for (final at in [before, _unmarked[chat]]) {
      if (at != null && (first == null || at.isBefore(first))) first = at;
    }
    return first;
  }

  /// What to show for the plain text [m]; null when the store could not say (never "passed").
  Future<Message?> _judge(
    Message m,
    bool fresh,
    CipherChatMemory memory,
    Map<String, Future<DateTime?>> asked,
  ) async {
    final DateTime? first;
    try {
      // Fixed once per chat and page: a mark written while the page is judged counts for all of it.
      first = await (asked[m.conversationId] ??= _heldFrom(
        m.conversationId,
        memory,
      ));
    } catch (_) {
      return null;
    }
    // shortcut: history older than what this phone holds trusts backdated plain rows (a fresh install holds nothing); closing it needs the sender to sign the lock fact (Private Chats step 6)
    // If the server leaves a chat out of the list, deleteConversation wipes its rows and sync_state; the held mark survives, so only rows backdated before the first locked message pass, the same limit as a fresh install.
    // A plain text the server refuses after the first locked text: one that is new to the phone, sits in the range it holds, or was shut before is not trusted by its date.
    if (first == null) return m;
    final shut = m.withPlain(lockedBodyPlaceholder, null);
    if (m.createdAt.isAfter(first)) return shut;
    final doubted = await _doubted(m, fresh);
    if (doubted == null) return null;
    return doubted ? shut : m;
  }

  /// True when a plain text [m] should be doubted for a reason other than its date: its stored copy is the locked placeholder (the guard shut it before); or it is not stored with readable text and it just arrived ([fresh]) or lies inside the range of the chat this phone already holds. Store missing: false (the date rule alone decides); store not answering (busy, closed, damaged, any fault): null. A fresh install has no range, so history older than what it holds stays on the date rule.
  Future<bool?> _doubted(Message m, bool fresh) async {
    final store = _store();
    if (store == null) return false;
    try {
      final Message? stored;
      DateTime? from;
      if (store is RowRangeStore) {
        // One read: a lock that begins or ends between two reads cannot pass for "nothing held".
        final read = await (store as RowRangeStore).rowAndRange(
          m.conversationId,
          m.id,
        );
        if (read == null) return null;
        stored = read.row;
        from = read.from;
      } else {
        final near = await store.around(m.conversationId, m.id, each: 0);
        stored = near.where((s) => s.id == m.id).firstOrNull;
        if (stored == null && !fresh) {
          from = (await store.syncState(m.conversationId))?.contiguousFrom;
        }
      }
      if (stored != null) {
        if (!isLockedPlaceholder(stored.body)) return false;
        // Shut only because the store could not answer: its date is trusted only when the store noted, as the row was first written, that it lay outside the range then held.
        if (stored.sealed == notKnownOutsideSeal) return fresh;
        return true;
      }
      if (fresh) return true;
      return from != null && !m.createdAt.isBefore(from);
    } catch (_) {
      // Could not read is not "nothing held": not known, asked again.
      return null;
    }
  }

  /// Opens one locked row [m]; never decrypts the same ciphertext twice (the memory of this run, then the stored copy, answer first). [keys] holds the peers' checked keys already looked up in this call.
  Future<Message> _openOne(
    Message m,
    Map<String, Result<ClaimedKeys?>> keys,
    String? owner,
  ) async {
    // Read before the first wait: the member the caller started for.
    final me = owner ?? _me();
    final cipher = m.ciphertext!;
    final hash = sha256.convert(utf8.encode(cipher)).toString();
    final slot = '${m.id}:$hash';
    final store = _store();
    Message? stored;
    if (store != null) {
      final near = await store.around(m.conversationId, m.id, each: 0);
      stored = near.where((s) => s.id == m.id).firstOrNull;
    }
    if (_me() != me) return m.withPlain(lockedBodyPlaceholder, null);
    // A deleted row stays deleted: never decrypted, never written over.
    if (stored?.deletion != null) return stored!;
    // The server may not move a stored text to another sender: the stored row is shown as it is, never relabelled.
    if (stored != null && stored.senderId != m.senderId) return stored;
    final have = stored != null && !isLockedPlaceholder(stored.body)
        ? stored
        : null;
    final unreadable = m.withPlain(lockedBodyPlaceholder, null);
    // A stored plaintext is never replaced by a failure. Someone else's edit that does not open leaves the stored row as it is: old text never carries the new edit mark.
    final fallback = have == null
        ? unreadable
        : m.editedAt != null && m.senderId != me
        ? have
        : m.withPlain(have.body, have.linkPreview, sealed: have.sealed);
    if (me == null) return fallback;
    // The sender's own row is never decrypted: this phone's stored copy is the text.
    if (m.senderId == me) return fallback;
    final done = _done[slot];
    if (done != null) {
      return isLockedPlaceholder(done.body)
          ? fallback
          : m.withPlain(done.body, done.linkPreview, sealed: hash);
    }
    if (have != null && have.sealed == hash) {
      return m.withPlain(have.body, have.linkPreview, sealed: hash);
    }
    final engine = _engine();
    if (engine == null) return fallback;
    final cache = _cache;
    // A pre-key message can create a session (and drop the old ones), so it always asks the server; a normal message may use the kept keys.
    final looked = cache == null
        ? (keys[m.senderId] ??= await _peerKey(m.senderId))
        : m.olmType == 0
        ? (keys[m.senderId] = await cache.get(m.senderId, fresh: true))
        : (keys[m.senderId] ??= await cache.get(m.senderId));
    // Disposed while the key lookup ran: never decrypt (it would use up the one-time message on a dead opener).
    // Also after another sign-in: nothing is decrypted or left waiting.
    if (_disposed || _me() != me) return fallback;
    final peerKey = switch (looked) {
      Ok(:final value) => value,
      Err() => null,
    };
    if (peerKey == null) {
      _wait(m);
      return fallback;
    }
    var savedByEngine = false;
    final result = await engine.decrypt(
      peerUserId: m.senderId,
      peerIdentityKey: peerKey.identityKey,
      ciphertext: cipher,
      olmType: m.olmType!,
      // Written inside the engine's transaction (the store and the engine share one database), so the session never advances without the text; a throw rolls the step back. An unreadable envelope or a hidden row is never written.
      save: store == null
          ? null
          : PlaintextSave.write((decrypted) async {
              final env = decodeEnvelope(decrypted, m.id);
              if (env == null || _forgotten.contains(m.id)) return;
              await store.upsertAll([
                m.withPlain(env.text, env.card, sealed: hash),
              ]);
              // Hidden while this write waited on the disk: take the row out again.
              if (_forgotten.contains(m.id)) await store.remove(m.id);
              savedByEngine = true;
            }),
    );
    // Another member signed in while it ran: nothing of the old one waits for them.
    if (_me() != me) return fallback;
    switch (result) {
      case Ok(:final value):
        final env = decodeEnvelope(value, m.id);
        if (env == null) {
          _remember(slot, unreadable);
          return fallback;
        }
        // Hidden while this decrypt ran: the text is dropped, never stored or shown.
        if (_forgotten.contains(m.id)) return fallback;
        final plain = m.withPlain(env.text, env.card, sealed: hash);
        _pending.remove(m.id);
        _publish();
        // Never kept for a member who signed in meanwhile.
        if (_me() == me) _remember(slot, plain);
        // The ratchet moved, so this message can never be opened again: the engine saved the text with it (see save above); this write repeats it for an engine that does not run the save, and keeps it in memory even if it fails.
        try {
          if (!savedByEngine) await store?.upsertAll([plain]);
          if (_forgotten.contains(m.id)) await store?.remove(m.id);
          // A deletion that landed while decrypting wins over the text.
          final near = await store?.around(m.conversationId, m.id, each: 0);
          final now = near?.where((s) => s.id == m.id).firstOrNull;
          if (now?.deletion != null) return now!;
        } catch (_) {}
        return plain;
      // A busy store waits like a missing session: asked again, not "could not be opened".
      case Err(failure: SessionPendingFailure() || SessionStoreFailure()):
        _wait(m);
        return fallback;
      case Err(failure: UnreadableMessageFailure()):
        _cache?.drop(m.senderId);
        _remember(slot, unreadable);
        return fallback;
      case Err():
        return fallback;
    }
  }

  /// Whether [out] is the text of [m]'s own ciphertext: only then has the row stopped waiting.
  bool _opened(Message out, Message m) =>
      out.sealed == sha256.convert(utf8.encode(m.ciphertext!)).toString();

  void _remember(String slot, Message result) {
    // shortcut: dropped wholesale at 1000, the store still answers
    if (_done.length > 1000) _done.clear();
    _done[slot] = result;
  }

  void _wait(Message m) {
    _claim();
    _cache?.drop(m.senderId);
    if (!_pending.containsKey(m.id) && _pending.length >= 200) {
      _pending.remove(_pending.keys.first);
    }
    _pending[m.id] = m;
    _publish();
    _schedule();
  }

  /// Asks the store again, with growing pauses, until every unwritten mark is written and every unsure row is judged. Stops on [reset] and [dispose].
  void _askLater() {
    if (_disposed || _asking || _askTimer != null) return;
    if (_unsure.isEmpty && _unmarked.isEmpty) {
      _askPause = _firstAsk;
      return;
    }
    _askTimer = Timer(_askPause, () {
      _askTimer = null;
      unawaited(_askAgain());
    });
    _askPause *= 2;
    if (_askPause > _longestAsk) _askPause = _longestAsk;
  }

  Future<void> _askAgain() async {
    final memory = _memory();
    if (_disposed || memory == null) return;
    final me = _me();
    // Signed out, or another member: what waited is dropped and nothing is asked.
    _claim();
    if (me == null) {
      _unsure.clear();
      _unmarked.clear();
      _publish();
      return;
    }
    bool stale() => _disposed || _me() != me;
    _asking = true;
    try {
      for (final chat in _unmarked.keys.toList()) {
        final at = _unmarked[chat];
        if (at == null || stale()) continue;
        try {
          await memory.markHeld(chat, at);
          if (!stale() && _unmarked[chat] == at) _unmarked.remove(chat);
        } catch (_) {}
      }
      final asked = <String, Future<DateTime?>>{};
      for (final entry in _unsure.values.toList()) {
        if (stale()) return;
        final m = entry.row;
        final out = await _judge(m, entry.fresh, memory, asked);
        // Still not known, or dropped or replaced (reset, forget, a newer row) during the wait.
        if (out == null || stale() || !identical(_unsure[m.id]?.row, m)) {
          continue;
        }
        // The answer is written over the "not known" placeholder, also when no screen listens.
        final store = _store();
        try {
          if (store != null) {
            // The row as it is now, before anything is written and again before anything is sent: it may have been deleted or edited meanwhile (the write itself refuses an older edit).
            if (await _changedNow(store, m)) {
              _unsure.remove(m.id);
              _publish();
              continue;
            }
            if (stale()) return;
            await store.upsertAll([out]);
            if (await _changedNow(store, m)) {
              _unsure.remove(m.id);
              _publish();
              continue;
            }
          }
        } catch (_) {
          continue;
        }
        if (stale() || !identical(_unsure[m.id]?.row, m)) continue;
        _unsure.remove(m.id);
        _publish();
        if (!isLockedPlaceholder(out.body) && !_reopened.isClosed) {
          _reopened.add(out);
        }
      }
    } finally {
      _asking = false;
      _askLater();
    }
  }

  /// Whether the stored row of [m] is deleted or holds a newer edit, so this answer is dropped; throws when the store could not say, so it is asked again.
  Future<bool> _changedNow(MessageStore store, Message m) async {
    final Message? row;
    if (store is RowRangeStore) {
      final read = await (store as RowRangeStore).rowAndRange(
        m.conversationId,
        m.id,
      );
      if (read == null) throw StateError('row not read');
      row = read.row;
    } else {
      final near = await store.around(m.conversationId, m.id, each: 0);
      row = near.where((s) => s.id == m.id).firstOrNull;
    }
    if (row == null) return false;
    if (row.deletion != null) return true;
    final stored = row.editedAt;
    final mine = m.editedAt;
    return stored != null && (mine == null || stored.isAfter(mine));
  }

  /// Waits longer after each try (5 s up to 5 min), five tries, then stops until the next open.
  void _schedule() {
    if (_disposed || _timer != null || _tries >= _retryDelays.length) return;
    _timer = Timer(_retryDelays[_tries++], () {
      _timer = null;
      unawaited(_retryAll());
    });
  }

  Future<void> _retryAll() => _serial<void>(() async {
    if (_disposed) return;
    for (final peer in {for (final m in _pending.values) m.senderId}) {
      if (_disposed) return;
      try {
        await _retryPending(peer, const {});
      } catch (_) {}
    }
    if (_disposed) return;
    if (_pending.isEmpty) {
      _tries = 0;
    } else {
      _schedule();
    }
  });

  @override
  Future<void> openWaiting(String peerUserId) => _serial<void>(() async {
    if (_disposed) return;
    try {
      await _retryPending(peerUserId, const {});
    } catch (_) {}
  });

  /// Opens the rows of [peer] that waited for a session (except [skip], the rows of the call in progress) and sends each one that opened on [reopened].
  Future<void> _retryPending(String peer, Set<String> skip) async {
    _claim();
    final me = _me();
    final waiting = [
      for (final m in _pending.values)
        if (m.senderId == peer && !skip.contains(m.id)) m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final keys = <String, Result<ClaimedKeys?>>{};
    for (final m in waiting) {
      if (_disposed) return;
      final opened = await _openOne(m, keys, me);
      // Another member signed in meanwhile: nothing of the old one goes out.
      if (_disposed || _me() != me) return;
      if (opened.deletion != null) {
        _pending.remove(m.id);
        continue;
      }
      if (_opened(opened, m)) {
        _pending.remove(m.id);
        if (!_reopened.isClosed && !_forgotten.contains(m.id)) {
          _reopened.add(opened);
        }
      }
    }
    _publish();
  }
}

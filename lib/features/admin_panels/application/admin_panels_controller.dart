import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_assembler.dart';
import '../domain/admin_item.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_mock_approval.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_models.dart';
import '../domain/admin_panels_repository.dart';
import '../domain/admin_push.dart';
import '../domain/admin_seen_store.dart';
import '../domain/admin_snapshot.dart';
import '../domain/admin_out_record.dart';
import '../domain/admin_question_draft.dart';
import '../domain/admin_snapshot_store.dart';
import 'admin_drafts.dart';
import 'admin_files_controller.dart';
import 'admin_conn_watch.dart';
import 'admin_panels_state.dart';
import 'admin_send_log.dart';

/// The repository for the owner-only panels (set in main).
final adminPanelsRepositoryProvider = Provider<AdminPanelsRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// The server's nudge that a new down row exists (set in main; never pushes until then). The poll stays as the fallback.
final adminPushProvider = Provider<AdminPush>((_) => const NoAdminPush());

/// The phone unlock asked before the panels open (set in main).
final adminUnlockProvider = Provider<AdminUnlock>(
  (_) => throw UnimplementedError('override in main'),
);

/// Where the last complete snapshot is kept on the phone (set in main).
final adminSnapshotStoreProvider = Provider<AdminSnapshotStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// Which items the owner has seen, kept on the phone (set in main; memory only until then).
final adminSeenStoreProvider = Provider<AdminSeenStore>(
  (_) => MemoryAdminSeenStore(),
);

/// How often the panels ask the server for news (light: one small call; runs only while the app is in the foreground).
const adminPollEvery = Duration(seconds: 5);

/// The faster rate for [adminFastPollFor] after any successful send, so the computer's answer shows quickly.
const adminFastPollEvery = Duration(seconds: 1);
const adminFastPollFor = Duration(seconds: 20);

/// The same while the link screen waits for the computer's code.
const adminLinkPollEvery = Duration(seconds: 8);

/// The clock of the panels (tests replace it).
final adminClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// The owner's own file picker is open: going to the background does not lock for at most [adminPickerHold].
const adminPickerHold = Duration(minutes: 2);

/// An answer with no result after this long shows as 'not sent yet'.
const adminAnswerWait = Duration(minutes: 3);

/// The loading line of a conversation history gives up after this long (the computer may be off).
const adminHistWait = Duration(seconds: 30);

/// How long "Talk in the Box" waits for the computer's result, and how long the phone then waits for the new conversation to arrive in the feed.
const adminTalkWait = Duration(seconds: 30);

/// The panels' state; it is dropped when the screen is left.
/// Null also for a failure the screen already shows as "Not sent": then no
/// notice, and the box does not keep the text too.
Failure? adminUnshown(Failure? f) =>
    f is NetworkFailure && f.reason == 'shown' ? null : f;

final adminPanelsProvider =
    NotifierProvider.autoDispose<AdminPanelsController, AdminPanelsState>(
      AdminPanelsController.new,
    );

/// Unlock, link and foreground-only refresh of the owner-only panels.
class AdminPanelsController extends Notifier<AdminPanelsState> {
  Timer? _timer;
  StreamSubscription<void>? _push;
  bool _pushJoining = false;
  bool _foreground = false;

  /// The panels screen is open.
  bool _screen = false;

  /// Background count mode: the owner is in the app, no unlock yet.
  bool _bg = false;
  bool _busy = false;

  late final AdminConnWatch _conn = AdminConnWatch(
    now: () => ref.read(adminClockProvider)(),
    show: (c) {
      if (ref.mounted) state = state.copyWith(conn: c);
    },
  );

  /// Counts the rounds: a round that another replaced applies nothing.
  int _round = 0;

  /// Counts the schedules: a tick that another schedule replaced starts nothing.
  int _schedules = 0;

  /// Reads whose answer is still out, replaced ones too: a tap adds none beyond 3.
  int _openReads = 0;

  /// A round is waiting for the road: a tap may replace it.
  bool _asking = false;

  /// The id of the newest down row fetched so far (this screen session).
  int _lastId = 0;

  /// The epoch of the snapshot currently loaded or being built.
  int? _epoch;

  /// The highest down sequence applied in this screen session, null before the first row.
  int? _sessionSeq;

  /// When the last full resync was asked.
  DateTime? _resyncAt;

  /// The way the last pass fetched on: [_lastId] and [_sessionSeq] belong to it.
  AdminRail? _fetchRail;

  /// The road a saved [_lastId] was loaded for, until the first pass compared it.
  AdminRail? _lastIdRail;

  /// The way changed and its full snapshot has not arrived: its deltas are not listed.
  bool _awaiting = false;

  /// False until the awaited road was read once: what it holds then is older than our request.
  bool _drained = false;

  /// A full resend is still to be asked (the last request failed or none was sent).
  bool _resyncDue = false;

  /// A request failed in this pass: the next poll asks again, not this one.
  bool _resyncFailed = false;

  /// Failed resend requests in a row, and when the last one failed (slows retries so the hourly send limit is not used up).
  int _resyncFails = 0;
  DateTime? _resyncFailedAt;
  final _assembler = AdminAssembler();
  int _answerCounter = 0;

  /// Bumped by every clear of the saved data: a fetch already on its way then saves nothing.
  int _clears = 0;

  /// answer_id of messages whose send has not returned yet: they do not expire.
  final _inFlight = <Object?>{};

  bool _flushing = false;
  final _retryAfter = <String, DateTime>{};
  final _delay = <String, Duration>{};
  DateTime? _silentUntil;
  Timer? _retryTimer;

  /// Results that matched no answer, as 'epoch:upSeq:ok:code'.
  final _early = <String>{};

  /// Rows of read marks, file sends and resyncs, as 'epoch:upSeq': their results are not kept.
  final _noResult = <String>{};

  /// True only while the phone unlock prompt is open.
  bool _unlocking = false;

  /// Set only by the successful unlock of the latest [open]; open(), a lock and a wipe clear it. No "ready" without it.
  bool _unlocked = false;

  /// Counts [open] calls: only the latest one's unlock answer counts.
  int _opens = 0;

  /// The opening running now and the lock count it started at: a second one joins it.
  ({int lockedAt, Future<void> done})? _opening;

  /// The owner's own file picker is open: going to the background does not lock for at most [adminPickerHold].
  bool _pickerOpen = false;

  /// True while the owner's own file picker is open (see [holdForPicker]).
  bool get pickerOpen => _pickerOpen;

  /// The app went to the background while the picker was open (the hold timer runs).
  bool _heldPause = false;

  /// The lock came late (hold ran out, or the picker came back while hidden): the screen must ask the unlock again on resume.
  bool _heldLocked = false;
  Timer? _holdTimer;

  /// When the held pause began; a sleeping phone stops the timer, not the clock.
  DateTime? _heldAt;

  /// Counts lock() calls; open() gives up when it changed while it waited.
  int _lockCount = 0;

  /// Counts owner wipes; the Talk composer skips a file the picker returns after a wipe.
  int _wipeCount = 0;
  int get wipeCount => _wipeCount;

  /// Counts clears of the saved data (new link, wipe): nothing old is written after.
  int get clearCount => _clears;
  int get lockCount => _lockCount;

  /// The panels screen closes what lies above it.
  void Function()? onLocked;

  /// Set by beginWipe(); the next lock() then also runs while the unlock prompt is open.
  bool _wiping = false;

  /// Read marks not sent yet (conversation id -> upto); re-sent one per poll tick, cleared on success.
  final Map<String, int> _pendingRead = {};

  /// Per conversation with a history request pending: the hist_at it carried when asked (the answer is newer), and the timer that gives up waiting.
  final Map<String, int> _histBase = {};
  final Map<String, Timer> _histTimers = {};
  final Map<String, Completer<void>> _talkWaiters = {};
  Timer? _talkOpenTimer;

  /// When the last up message went out (the server allows 60 sends per hour); a new send restarts the fast-poll window.
  DateTime? _lastSendAt;

  @override
  AdminPanelsState build() {
    ref.onDispose(_stop);
    return const AdminPanelsState();
  }

  // A clock set back (negative time away) counts as time up.
  bool get _holdExpired {
    if (!_heldPause) return false;
    final timeAway = ref.read(adminClockProvider)().difference(_heldAt!);
    return timeAway.isNegative || timeAway >= adminPickerHold;
  }

  /// True when a pick started at [lockCount] == [since] must be dropped. Ask
  /// BEFORE holdForPicker(false).
  bool lockedSince(int since) => _lockCount != since || _holdExpired;

  /// Set before the Talk composer opens the device file picker, cleared (false) in finally. Clearing while the app is still in the background locks at once.
  void holdForPicker(bool on) {
    _pickerOpen = on;
    if (on) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_heldPause) {
      _heldPause = false;
      if (lock()) _heldLocked = true;
    }
  }

  /// The owner wipe (sign-out, revoked access) ends the picker hold first, so the lock that follows is never held.
  void endPickerHold() {
    _pickerOpen = false;
    _heldPause = false;
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  /// True once if the lock came late (see [_heldLocked]); the screen then re-opens with the unlock prompt.
  bool takeHeldLock() {
    final v = _heldLocked;
    _heldLocked = false;
    return v;
  }

  /// Asks the phone unlock, then the server; the panels open only after both.
  Future<void> open(String unlockReason) {
    final running = _opening;
    if (running != null && running.lockedAt == _lockCount) return running.done;
    late final Future<void> done;
    done = _open(unlockReason).whenComplete(() {
      if (identical(_opening?.done, done)) _opening = null;
    });
    _opening = (lockedAt: _lockCount, done: done);
    return done;
  }

  Future<void> _open(String unlockReason) async {
    final lockedAt = _lockCount;
    final mine = ++_opens;
    _unlocked = false;
    state = const AdminPanelsState();
    _unlocking = true;
    final AdminUnlockResult u;
    try {
      u = await ref.read(adminUnlockProvider).authenticate(unlockReason);
    } finally {
      _unlocking = false;
    }
    if (!ref.mounted || _lockCount != lockedAt || mine != _opens) return;

    if (u == AdminUnlockResult.cancelled) {
      state = state.copyWith(gate: AdminGate.cancelled);
      return;
    }
    if (u == AdminUnlockResult.noLock) {
      state = state.copyWith(gate: AdminGate.noLock);
      return;
    }
    _unlocked = true;

    final st = await ref.read(adminPanelsRepositoryProvider).status();
    if (!ref.mounted || _lockCount != lockedAt) return;
    // After the status call, so the first round below is the one new direct try.
    _endRest();
    await _apply(st, lockedAt);
  }

  /// Makes this phone's key and publishes it.
  Future<void> startLink() async {
    if (!_unlocked) return;
    state = state.copyWith(linkBusy: true, clearFailure: true);
    final lockedAt = _lockCount;
    final r = await ref.read(adminPanelsRepositoryProvider).startLink();
    if (!ref.mounted || _lockCount != lockedAt) return;
    switch (r) {
      case Err(:final failure):
        state = state.copyWith(linkBusy: false, failure: failure);
      case Ok(value: final s):
        await _apply(Ok(s), lockedAt);
    }
  }

  /// The owner tapped Matches on the code [shownCode] he saw.
  Future<void> confirmLink(String shownCode) async {
    if (!_unlocked) return;
    state = state.copyWith(linkBusy: true, clearFailure: true);
    final lockedAt = _lockCount;
    final r = await ref
        .read(adminPanelsRepositoryProvider)
        .confirmLink(shownCode);
    if (!ref.mounted || _lockCount != lockedAt) return;
    switch (r) {
      case Err(:final failure):
        state = state.copyWith(linkBusy: false, failure: failure);
      case Ok(value: final s):
        await _apply(Ok(s), lockedAt);
    }
  }

  /// Asks the status again (the link screen while it waits for the computer).
  Future<void> checkLink() async {
    if (state.gate != AdminGate.link || state.linkBusy) return;
    final lockedAt = _lockCount;
    final st = await ref.read(adminPanelsRepositoryProvider).status();
    await _apply(st, lockedAt);
  }

  /// True while the screen is on top and the app is in the foreground; the poll runs only then.
  void setForeground(bool on) {
    // The screen was left: a later opening asks anew, it joins nothing.
    if (!on) _opening = null;
    if (on) {
      if (_holdExpired) {
        endPickerHold();
        if (lock()) _heldLocked = true;
      }
      _heldPause = false;
      _holdTimer?.cancel();
      _holdTimer = null;
    }
    _screen = on;
    _foreground = _screen || _bg;
    // Back on screen: a resting direct road is tried again at once.
    // Locked panels are left to the unlock, which ends the rest itself.
    final shown = on && state.gate == AdminGate.ready;
    final resting = shown && directMiss?.why == AdminDirectWhy.resting;
    if (shown) _endRest();
    // _bg is false once disposed, so state is read only while alive.
    if (!on && _bg) {
      final g = state.gate;
      if (g == AdminGate.cancelled || g == AdminGate.noLock) {
        // Not now: this runs while the screen is being disposed.
        scheduleMicrotask(() {
          if (!ref.mounted || _screen || state.gate != g) return;
          state = const AdminPanelsState();
          _schedule();
          unawaited(refresh());
        });
      }
    }
    if (_foreground) {
      _schedule();
      if (on && state.gate == AdminGate.ready && (_conn.stale || resting)) {
        scheduleMicrotask(() {
          if (ref.mounted && _foreground) unawaited(_readNow());
        });
      }
    } else {
      _conn.pause();
      _timer?.cancel();
      _timer = null;
      _syncPush();
    }
  }

  /// Owner in the foreground, panels closed: refresh the counts without asking the unlock.
  void startBackground() {
    if (_bg) return;
    _bg = true;
    _foreground = true;
    _schedule();
    if (state.gate == AdminGate.checking && !_unlocking) unawaited(refresh());
  }

  /// The home icon is gone (sign-out or leaving home): stop the background count; the screen's own poll, if open, goes on.
  void stopBackground() {
    _bg = false;
    _foreground = _screen;
    if (!_foreground) {
      _conn.pause();
      _timer?.cancel();
      _timer = null;
      _syncPush();
    }
  }

  /// The app went to the background: drops everything held in memory so the next open asks the unlock again. False (nothing done) only while the unlock prompt itself is open.
  bool lock() {
    final wiping = _wiping;
    _wiping = false;
    if (_unlocking && !wiping) return false;
    if (_pickerOpen) {
      if (!_heldPause) {
        _heldPause = true;
        _heldAt = ref.read(adminClockProvider)();
        _holdTimer = Timer(adminPickerHold, () {
          _holdTimer = null;
          _heldPause = false;
          _pickerOpen = false;
          if (lock()) _heldLocked = true;
        });
      }
      return false;
    }
    _dropAll();
    return true;
  }

  /// The owner wipe (sign-out, revoked access) calls this, then lock(): the lock is not skipped while the unlock prompt is open; every in-flight refresh/open sees the changed _lockCount and stops.
  void beginWipe() {
    _wipeCount++;
    _wiping = true;
    _unlocked = false;
    endPickerHold();
  }

  void _dropAll() {
    _lockCount++;
    _round++;
    _busy = false;
    _asking = false;
    _unlocked = false;
    _stop();
    _lastId = 0;
    _lastIdRail = null;
    _sessionSeq = null;
    _epoch = null;
    _resyncAt = null;
    _awaiting = false;
    _resyncDue = false;
    _pendingRead.clear();
    _retryAfter.clear();
    _delay.clear();
    _retryTimer?.cancel();
    _silentUntil = null;
    _assembler.reset();
    state = const AdminPanelsState();
    unawaited(ref.read(adminDraftsProvider).forget());
    onLocked?.call();
  }

  /// Fetches what the computer sent.
  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    _asking = true;
    final round = ++_round;
    _openReads++;
    final started = ref.read(adminClockProvider)();
    final lockedAt = _lockCount;
    bool dead() => !ref.mounted || _lockCount != lockedAt || round != _round;
    try {
      final repo = ref.read(adminPanelsRepositoryProvider);
      final st = await repo.status();
      if (dead()) return;
      switch (st) {
        case Err(:final failure):
          // Keep showing what is there.
          state = state.copyWith(failure: failure);
          _conn.failed(started);
          return;
        case Ok(value: final s):
          // Background count mode never changes the gate: the screen does.
          if (state.gate == AdminGate.checking &&
              (s == null || s.phase != AdminLinkPhase.linked)) {
            unawaited(_clearSaved());
            await _wipeFiles();
            return;
          }
          if (s == null || s.phase != AdminLinkPhase.linked) {
            _resetSync();
            await _apply(st, lockedAt);
            return;
          }
          if (_epoch != null && _epoch != s.epoch) {
            // A new link: the pages above go too, what they show is wiped.
            if (state.gate == AdminGate.ready) onLocked?.call();
            _resetSync();
            await _wipeFiles();
            if (!ref.mounted || _lockCount != lockedAt) return;
          }
          _epoch = s.epoch;
          _conn.hold();
          if (state.gate == AdminGate.checking) {
            await _loadSaved(s.epoch, s.rail);
            if (!ref.mounted || _lockCount != lockedAt) return;
          }
          // This whole pass stays on the way status() chose.
          final road = s.road ?? AdminRoad.of(repo);
          // status() is asked again after the saved position was loaded: its road may differ.
          final loadedFor = _lastIdRail;
          final moved =
              (loadedFor != null && loadedFor != s.rail) ||
              (_fetchRail == null ? s.railChanged : _fetchRail != s.rail);
          _fetchRail = s.rail;
          _lastIdRail = null;
          _resyncFailed = false;
          if (moved) {
            // Another road: what waits tries it at once.
            _retryAfter.clear();
            _delay.clear();
            // The other way has its own row ids and down numbers: read from the start and ask for a full snapshot.
            _lastId = 0;
            _sessionSeq = null;
            _resyncAt = null;
            _assembler.reset();
            _awaiting = true;
            _drained = false;
            _resyncDue = true;
            _resyncFails = 0;
            unawaited(_push?.cancel());
            _push = null;
            _syncPush();
            // lastId -1 = waiting for this way's snapshot; survives a lock or restart.
            if (state.hasSnapshot) {
              await ref
                  .read(adminSnapshotStoreProvider)
                  .save(
                    AdminSavedSnapshot(
                      epoch: s.epoch,
                      lastId: -1,
                      snapshot: state.snapshot,
                      rail: s.rail,
                    ),
                  );
              if (!ref.mounted || _lockCount != lockedAt) return;
            }
          }
          // The request went through but no snapshot came: ask again every 2 minutes.
          final asked = _resyncAt;
          final overdue =
              _awaiting &&
              asked != null &&
              ref.read(adminClockProvider)().difference(asked) >=
                  const Duration(minutes: 2);
          // A road being waited for is read once before it is asked.
          if ((_resyncDue || overdue) && !(_awaiting && !_drained)) {
            await _resync(road);
            if (!ref.mounted || _lockCount != lockedAt) return;
          }
          final clears = _clears;
          final fetched = await road.fetch(_lastId);
          if (dead() || _clears != clears) return;
          _asking = false;
          switch (fetched) {
            case Err(:final failure):
              state = state.copyWith(failure: failure);
              _conn.failed(started);
              return;
            case Ok(value: final rows):
              await _applyRows(rows, s.epoch, lockedAt, road, clears);
              if (dead()) return;
              final direct = s.rail == AdminRail.direct;
              final gone = _conn.gone(
                direct: direct,
                oldAge: s.computerGone,
                dashboard: state.snapshot.dashboard,
              );
              // Old data while a fresh copy is on its way says nothing yet: orange, red after 20 s.
              if (!direct &&
                  gone &&
                  (_awaiting || state.syncing) &&
                  state.conn == AdminConn.connecting) {
                _conn.failed(started);
              } else {
                _conn.read(state.conn, direct: direct, gone: gone);
              }
          }
      }
    } finally {
      _openReads--;
      if (round == _round) {
        _busy = false;
        _asking = false;
      }
    }
  }

  Future<void> _applyRows(
    List<AdminRow> rows,
    int epoch,
    int lockedAt,
    AdminRoad road,
    int clears,
  ) async {
    final wipedAt = _wipeCount;
    final persisted = await road.lastDownSeq(epoch);
    if (!ref.mounted || _lockCount != lockedAt) return;
    // A wipe ends the pass; a plain lock still lets it finish saving.
    bool wiped() => !ref.mounted || _wipeCount != wipedAt || _clears != clears;

    var snap = state.snapshot;
    var has = state.hasSnapshot;
    var completed = false;
    var gap = false;
    var replayed = false;
    var applied = 0;
    final old = _awaiting && !_drained;

    final results = <AdminAnswerResult>[];
    final files = <AdminItem>[];
    for (final row in rows) {
      if (row.id > _lastId) _lastId = row.id;
      // Defence only: the fetch is already per epoch, so this never fires today.
      if (row.epoch != epoch) continue;

      // A replay or a repeat is refused, row by row.
      final floor = max(persisted, _sessionSeq ?? 0);
      if (row.seq <= floor) {
        if (row.seq <= persisted) replayed = true;
        continue;
      }

      if (floor > 0 && row.seq > floor + 1) {
        gap = true;
        if (row.message == null) continue;
      }
      // After a gap no delta is applied until a fresh snapshot completes.
      if (gap && row.message is AdminDelta) continue;

      _sessionSeq = row.seq;
      applied++;

      switch (row.message) {
        case final AdminSnapshotPart part:
          results.addAll(part.results);
          files.addAll(part.files);
          final done = _assembler.addPart(part);
          // One that was there before we ask shows only when nothing else can, and never ends the wait.
          if (done != null && !(old && has)) {
            // A resync carries only the last 200 messages: keep the older ones already stored.
            snap = done.keepOlderMessages(snap);
            has = true;
            gap = false;
            if (!old) {
              completed = true;
              _awaiting = false;
              _resyncDue = false;
            }
          }
        case final AdminDelta d:
          results.addAll(d.results);
          files.addAll(d.files);
          if (has && !_awaiting && d.cursor > snap.cursor) {
            snap = snap.withDelta(d.items, d.cursor);
          }
        case null:
          break;
      }
    }

    if (_awaiting) _drained = true;

    if (replayed && applied == 0 && !(has && _awaiting)) {
      // No saved snapshot to replay onto: fetch a fresh one instead of locking the owner out.
      if (!has) {
        await _resync(road);
        return;
      }
      state = state.copyWith(failure: const DeniedFailure());
      return;
    }

    final seq = _sessionSeq;
    if (wiped()) return;
    if (has && rows.isNotEmpty) {
      await ref
          .read(adminSnapshotStoreProvider)
          .save(
            AdminSavedSnapshot(
              epoch: epoch,
              lastId: _awaiting ? -1 : _lastId,
              snapshot: snap,
              rail: _fetchRail ?? AdminRail.cloud,
            ),
          );
    }
    if (wiped()) return;
    if (seq != null && seq > persisted) {
      await road.saveLastDownSeq(epoch, seq);
    }
    if (wiped()) return;
    // An own line that names a file proves that file arrived.
    final arrived = {
      for (final m in snap.messages)
        if (m.from == 'owner' && m.fileId != null) m.fileId!,
    };
    if (files.isNotEmpty || arrived.isNotEmpty) {
      unawaited(
        ref
            .read(adminFilesProvider.notifier)
            .ingest(
              files,
              bridgeUid: snap.dashboard?.bridgeUid,
              arrived: arrived,
              lineConvs: {
                for (final m in snap.messages)
                  if (m.from == 'owner') ?m.fileId: ?m.conv,
              },
            ),
      );
    }

    if (_lockCount != lockedAt) return;
    _applyResults(results);
    _expireAnswers();

    // A question that changed or is gone takes its unsent answer with it. Only when unlocked: background count mode must not decrypt the drafts.
    if (state.gate == AdminGate.ready) {
      final now = {
        for (final q in snap.questions) q.id: adminQuestionFingerprint(q),
      };
      final changed = <String>{};
      for (final q in state.snapshot.questions) {
        if (now[q.id] != adminQuestionFingerprint(q)) {
          // A gone question keeps its answer on its way: the result still counts.
          if (now.containsKey(q.id) ||
              state.latestAnswer('question', id: q.id)?.status !=
                  AdminAnswerStatus.sending) {
            changed.add(q.id);
          }
          unawaited(ref.read(adminDraftsProvider).removeQuestion(q.id));
        }
      }
      if (changed.isNotEmpty) {
        // An unconfirmed answer of a changed or gone question is dropped with it.
        state = state.copyWith(
          sentQuestions: state.sentQuestions.difference(changed),
          answers: [
            for (final a in state.answers)
              if (a.kind != 'question' ||
                  a.status == AdminAnswerStatus.sent ||
                  !changed.contains(a.targetId))
                a,
          ],
        );
      }
    }
    // The connection is back: waiting messages go without sitting out their wait.
    if (state.failure != null) {
      _retryAfter.clear();
      _delay.clear();
    }
    final first = !state.hasSnapshot && has;
    state = state.copyWith(
      snapshot: snap,
      hasSnapshot: has,
      syncing: completed ? false : state.syncing,
      clearFailure: true,
      histPending: _histStillPending(snap),
    );
    _dropConfirmedPins(snap);
    _dropConfirmedCmds(snap);

    // A complete snapshot is the truth: drafts of items that are gone are dropped.
    // Only when unlocked: background count mode must not decrypt the drafts.
    if (completed && state.gate == AdminGate.ready) {
      final drafts = ref.read(adminDraftsProvider);
      unawaited(drafts.prune('q:', {for (final q in snap.questions) q.id}));
      unawaited(drafts.prune('qc:', {for (final q in snap.questions) q.id}));
      unawaited(
        drafts.prune('talk:', {
          'new',
          for (final c in snap.conversations) c.id,
        }),
      );
    }

    await _ensureSeen();
    if (!ref.mounted || _lockCount != lockedAt) return;
    // The first snapshot after a start: what was stored comes back now.
    if (first && state.gate == AdminGate.ready) unawaited(_restoreSent());
    if (_early.isNotEmpty) _keepEarly();
    _settleByRows();
    unawaited(_flushWaiting());
    if (!has || gap || (_awaiting && _resyncDue)) await _resync(road);
  }

  /// Drops the Done and switch choices the snapshot [snap] now shows (or whose conversation is gone).
  void _dropConfirmedCmds(AdminSnapshot snap) {
    if (state.cmdOverride.isEmpty) return;
    final d = snap.dashboard;
    final left = {...state.cmdOverride}
      ..removeWhere((key, on) {
        if (key.startsWith('done:')) {
          final id = key.substring(5);
          final c = snap.conversations.where((c) => c.id == id).firstOrNull;
          return c == null || c.isDone == on;
        }
        final mode = d?.focusMode;
        final feed = switch (key) {
          'switch:eco' => d?.ecoOn,
          'switch:focus' => mode == null ? null : mode == 'focus',
          'switch:ultra' => mode == null ? null : mode == 'ultra',
          _ => null,
        };
        return feed == on;
      });
    if (left.length != state.cmdOverride.length) {
      state = state.copyWith(cmdOverride: left);
    }
  }

  /// Drops the pin choices the snapshot [snap] now shows (or whose conversation is gone).
  void _dropConfirmedPins(AdminSnapshot snap) {
    if (state.pinOverride.isEmpty) return;
    final left = {...state.pinOverride}
      ..removeWhere((id, on) {
        final c = snap.conversations.where((c) => c.id == id).firstOrNull;
        return c == null || c.isPinned == on;
      });
    if (left.length != state.pinOverride.length) {
      state = state.copyWith(pinOverride: left);
    }
  }

  /// Applies the computer's results to the answers sent from this phone.
  void _applyResults(List<AdminAnswerResult> results) {
    if (results.isEmpty) return;
    final answers = [...state.answers];
    var questions = state.sentQuestions;
    var tasks = state.decidedTasks;
    final used = <String>{};
    for (final result in results) {
      final key =
          '${result.epoch}:${result.upSeq}:${result.ok}:${result.code?.name}';
      final i = answers.indexWhere(
        (a) =>
            a.epoch == result.epoch &&
            a.upSeq == result.upSeq &&
            (a.status == AdminAnswerStatus.sending ||
                a.status == AdminAnswerStatus.notSentYet),
      );
      if (i < 0) {
        if (!_noResult.contains('${result.epoch}:${result.upSeq}')) {
          _early.add(key);
        }
        continue;
      }
      used.add(key);
      final answer = answers[i];
      final target = answer.targetId;
      if (answer.kind == 'talk') {
        unawaited(
          ref
              .read(adminDraftsProvider)
              .updateOut(
                '${answer.message['answer_id']}',
                (r) => result.ok
                    ? null
                    : AdminOutRecord(r.sent, code: result.code?.name),
              ),
        );
      }
      if (result.ok) {
        answers[i] = answer.copyWith(
          status: AdminAnswerStatus.sent,
          resultConv: result.conv,
        );
        if (target != null && answer.kind == 'question') {
          questions = {...questions, target};
          unawaited(ref.read(adminDraftsProvider).removeQuestion(target));
        }
        if (target != null && answer.kind == 'task') {
          tasks = {...tasks, target};
        }
      } else {
        answers[i] = answer.copyWith(
          status: AdminAnswerStatus.notSent,
          code: result.code,
        );
        if (answer.kind == 'talk') {
          unawaited(
            ref
                .read(adminFilesProvider.notifier)
                .markRefused('${answer.message['answer_id']}'),
          );
          unawaited(
            ref
                .read(adminFilesProvider.notifier)
                .markTakeBackRefused(answer.conv, '${answer.message['text']}'),
          );
        }
        if (answer.kind == 'pin' && answer.conv != null) {
          state = state.copyWith(
            pinOverride: {...state.pinOverride}..remove(answer.conv),
          );
        }
        final cmdKey = switch (answer.kind) {
          'done' => 'done:${answer.conv}',
          'switch' => 'switch:${answer.message['switch']}',
          _ => null,
        };
        if (cmdKey != null) {
          state = state.copyWith(
            cmdOverride: {...state.cmdOverride}..remove(cmdKey),
          );
        }
        if (target != null) {
          if (answer.kind == 'question') {
            unawaited(ref.read(adminDraftsProvider).unmarkSent(target));
          }
          questions = {...questions}..remove(target);
          tasks = {...tasks}..remove(target);
        }
      }
    }
    _early.removeAll(used);
    final kept = state.seen?['results'];
    if (kept != null && used.any(kept.contains)) {
      _saveSeen('results', kept.difference(used));
    }
    state = state.copyWith(
      answers: answers,
      sentQuestions: questions,
      decidedTasks: tasks,
    );
    for (final a in answers) {
      final w = _talkWaiters[a.message['answer_id']];
      if (a.status != AdminAnswerStatus.sending &&
          w != null &&
          !w.isCompleted) {
        w.complete();
      }
    }
  }

  /// Marks the answers with no result after adminAnswerWait as not sent yet.
  void _expireAnswers() {
    final now = ref.read(adminClockProvider)();
    final answers = [...state.answers];
    var changed = false;
    var questions = state.sentQuestions;
    var tasks = state.decidedTasks;
    for (var i = 0; i < answers.length; i++) {
      final a = answers[i];
      if (a.status != AdminAnswerStatus.sending) continue;
      // Waiting for the computer: it keeps its clock.
      if (a.upSeq == 0) continue;
      if (now.difference(a.sentAt) < adminAnswerWait) continue;
      if (_inFlight.contains(a.message['answer_id'])) continue;
      answers[i] = a.copyWith(status: AdminAnswerStatus.notSentYet);
      changed = true;
      final target = a.targetId;
      if (target != null) {
        questions = {...questions}..remove(target);
        tasks = {...tasks}..remove(target);
      }
    }
    if (!changed) return;
    state = state.copyWith(
      answers: answers,
      sentQuestions: questions,
      decidedTasks: tasks,
    );
  }

  /// Keeps on the phone the results that matched no answer: the unlock, and so
  /// the stored answers, may come later (also after the app was closed).
  void _keepEarly() {
    if (state.seen == null) return;
    final old = state.seen?['results'] ?? const <String>{};
    final all = {...old, ..._early}.toList();
    final next = all.skip(max(0, all.length - 100)).toSet();
    _early.clear();
    if (next.length == old.length && old.containsAll(next)) return;
    _saveSeen('results', next);
  }

  /// After the unlock: answers stored as on their way are shown as sending
  /// again; records of changed or closed questions are dropped.
  Future<void> _restoreSent() async {
    if (!state.hasSnapshot) return;
    final lockedAt = _lockCount;
    final drafts = ref.read(adminDraftsProvider);
    final stored = await drafts.choices();
    if (!ref.mounted || _lockCount != lockedAt) return;
    final out = await drafts.outRecords(ref.read(adminClockProvider)());
    if (!ref.mounted || _lockCount != lockedAt) return;
    final live = {
      for (final q in state.snapshot.questions)
        q.id: adminQuestionFingerprint(q),
    };
    final answers = [...state.answers];
    var questions = state.sentQuestions;
    var tasks = state.decidedTasks;
    for (final e in stored.entries) {
      if (live[e.key] != e.value.fingerprint) {
        unawaited(drafts.removeQuestion(e.key));
        continue;
      }
      final m = e.value.sent;
      if (m == null ||
          answers.any(
            (a) => a.message['answer_id'] == m.message['answer_id'],
          )) {
        continue;
      }
      answers.add(
        AdminAnswer(
          epoch: m.epoch,
          upSeq: m.upSeq,
          message: m.message,
          sentAt: DateTime.fromMillisecondsSinceEpoch(m.at, isUtc: true),
        ),
      );
      questions = {...questions, e.key};
    }
    final codes = AdminAnswerCode.values.asNameMap();
    for (final r in out) {
      final kind = r.sent.message['kind'];
      // Questions come back from their own records above.
      if ((kind == 'question' && r.code == null) ||
          (kind == 'task' && r.sent.upSeq != 0) ||
          answers.any((a) => a.message['answer_id'] == r.answerId)) {
        continue;
      }
      if (kind == 'task' && r.code == null) {
        tasks = {...tasks, r.sent.message['id'] as String};
      }
      final refused = r.code;
      answers.add(
        AdminAnswer(
          epoch: r.sent.epoch,
          upSeq: r.sent.upSeq,
          message: r.sent.message,
          sentAt: DateTime.fromMillisecondsSinceEpoch(r.sent.at, isUtc: true),
          held: r.sent.upSeq == 0,
          status: refused == null
              ? AdminAnswerStatus.sending
              : AdminAnswerStatus.notSent,
          code: refused == null
              ? null
              : codes[refused] ?? AdminAnswerCode.badRequest,
          refusal: AdminRefusal.values.asNameMap()[r.refusal],
        ),
      );
    }
    state = state.copyWith(
      answers: answers,
      sentQuestions: questions,
      decidedTasks: tasks,
    );
    _applyResults([
      for (final r in {...?state.seen?['results'], ..._early})
        if (r.split(':') case [final e, final u, final ok, final code])
          AdminAnswerResult(
            epoch: int.parse(e),
            upSeq: int.parse(u),
            ok: ok == 'true',
            code: codes[code],
          ),
    ]);
    _expireAnswers();
    unawaited(_flushWaiting());
  }

  /// Forgets everything fetched so far (the link changed).
  Future<void> _wipeFiles() async {
    try {
      await ref.read(adminFilesProvider.notifier).wipe();
    } catch (e) {
      // Error type only, never the message.
      dev.log(
        'admin files wipe failed: ${e.runtimeType}',
        name: 'sis.adminWipe',
      );
    }
  }

  /// The saved snapshot, the seen marks and the drafts are always wiped together.
  Future<void> _clearSaved() {
    _clears++;
    return Future.wait([
      ref.read(adminDraftsProvider).wipe(),
      ref.read(adminSnapshotStoreProvider).clear(),
      ref.read(adminSeenStoreProvider).clear(),
    ]);
  }

  void _resetSync() {
    _lastId = 0;
    _lastIdRail = null;
    _sessionSeq = null;
    _resyncAt = null;
    _awaiting = false;
    _resyncDue = false;
    _assembler.reset();
    _early.clear();
    _noResult.clear();
    _pendingRead.clear(); // a read mark for the old link is not sent on the new
    state = state.copyWith(
      snapshot: AdminSnapshot.empty,
      hasSnapshot: false,
      syncing: false,
      clearSeen: true,
      // What was sent to the old link is not offered to the new one.
      answers: const [],
      sentQuestions: const {},
      decidedTasks: const {},
    );
    unawaited(_clearSaved());
  }

  /// Shows the snapshot saved on the phone at once (only when it belongs to [epoch]); later rows are fetched after its last id.
  Future<void> _loadSaved(int epoch, AdminRail rail) async {
    if (state.hasSnapshot) return;
    final lockedAt = _lockCount;
    final store = ref.read(adminSnapshotStoreProvider);
    final saved = await store.load();
    if (!ref.mounted || _lockCount != lockedAt) return;
    if (saved == null) return;
    if (saved.epoch != epoch) {
      await _clearSaved();
      unawaited(_wipeFiles());
      return;
    }
    _epoch = epoch;
    // -1: the way changed before its snapshot arrived. A position read on the other road counts the same: its row ids are not this road's (also when saving the -1 failed).
    final waiting = saved.lastId < 0 || saved.rail != rail;
    if (waiting) {
      _awaiting = true;
      _drained = false;
      _resyncDue = true;
    }
    _lastId = waiting ? 0 : saved.lastId;
    _lastIdRail = rail;
    state = state.copyWith(snapshot: saved.snapshot, hasSnapshot: true);
    await _ensureSeen();
  }

  /// Loads what was seen (first run: everything now in the snapshot counts as seen) once a snapshot is shown.
  Future<void> _ensureSeen() async {
    if (state.seen != null || !state.hasSnapshot) return;
    final lockedAt = _lockCount;
    final store = ref.read(adminSeenStoreProvider);
    final saved = await store.load();
    if (!ref.mounted || _lockCount != lockedAt || state.seen != null) return;
    final seen = saved ?? adminTabIds(state.snapshot);
    if (saved == null) unawaited(store.save(seen));
    state = state.copyWith(seen: seen);
  }

  /// Marks every item now on [tab] ('talk', 'questions' or 'tasks') as seen.
  void markSeen(String tab) {
    final seen = state.seen;
    if (seen == null) return;
    final ids = adminTabIds(state.snapshot)[tab] ?? const <String>{};
    if (ids.difference(seen[tab] ?? const <String>{}).isEmpty) return;
    final next = {...seen, tab: ids};
    state = state.copyWith(seen: next);
    unawaited(ref.read(adminSeenStoreProvider).save(next));
  }

  /// The owner moved a bar button: keep the new order on this phone.
  void setBarOrder(List<int> order) =>
      _saveSeen('bar', {for (final n in order) '$n'});

  /// The owner opened a mock: it (this version) is seen.
  void markMockSeen(String mark) {
    final done = state.seen?['mock'] ?? const <String>{};
    if (done.contains(mark)) return;
    _saveSeen('mock', {...done, mark});
  }

  void _saveSeen(String key, Set<String> ids) {
    final seen = state.seen;
    if (seen == null) return;
    final next = {...seen, key: ids};
    state = state.copyWith(seen: next);
    unawaited(ref.read(adminSeenStoreProvider).save(next));
  }

  /// Asks the computer for a full snapshot, at most once a minute.
  Future<void> _resync(AdminRoad road) async {
    final lockedAt = _lockCount;
    final now = ref.read(adminClockProvider)();
    final at = _resyncAt;
    state = state.copyWith(syncing: true);
    if (_resyncFailed) return;
    final failedAt = _resyncFailedAt;
    if (_resyncFails >= 10 &&
        failedAt != null &&
        now.difference(failedAt) < const Duration(seconds: 30)) {
      return;
    }
    if (at != null && now.difference(at) < const Duration(seconds: 60)) return;
    // The app's own share of the server's hourly limit: held until a place is free.
    if (!ref.read(adminSendLogProvider).takeAuto(now)) {
      _resyncDue = true;
      return;
    }
    _resyncAt = now;
    final r = await road.send({'kind': 'resync'});
    if (r case Ok(value: final sent?)) {
      _noResult.add('${sent.epoch}:${sent.upSeq}');
    }
    if (!ref.mounted || _lockCount != lockedAt) return;
    _resyncDue = r is Err<AdminSentRef?>;
    if (!_resyncDue) _resyncFails = 0;
    if (r is Err<AdminSentRef?>) {
      _resyncAt = null;
      _resyncFailed = true;
      _resyncFails++;
      _resyncFailedAt = now;
      state = state.copyWith(failure: r.failure);
    }
  }

  /// A unique id for one answer (the computer applies an answer id once).
  /// A new answer id, for a caller that has to remember it.
  String newAnswerId() => _newAnswerId();

  String _newAnswerId() =>
      'a${ref.read(adminClockProvider)().microsecondsSinceEpoch}-${_answerCounter++}';

  /// Sends one up message; null = sent, else why not.
  Future<Failure?> _send(
    Map<String, Object?> message, {
    bool track = true,
    bool flush = false,
  }) async {
    final repo = ref.read(adminPanelsRepositoryProvider);
    final lockedAt = _lockCount;
    // Read marks have their own server limit; an attempt counts even when its answer is lost.
    if (message['kind'] != 'read' && !flush) {
      ref.read(adminSendLogProvider).own(ref.read(adminClockProvider)());
    }
    final wipedAt = _wipeCount;
    final clears = _clears;
    final question = message['kind'] == 'question'
        ? message['id'] as String?
        : null;
    final epoch = _epoch ?? state.link?.epoch;
    final tapped = ref.read(adminClockProvider)();
    void mark(int epoch, int upSeq) => unawaited(
      ref.read(adminDraftsProvider).markSent(question!, (
        epoch: epoch,
        upSeq: upSeq,
        at: tapped.millisecondsSinceEpoch,
        message: message,
      )),
    );
    final kind = message['kind'];
    final kept = kind == 'talk' || kind == 'question' || kind == 'task';
    final drafts = ref.read(adminDraftsProvider);
    final answerId = '${message['answer_id']}';
    AdminOutRecord record(int epoch, int upSeq) => AdminOutRecord((
      epoch: epoch,
      upSeq: upSeq,
      at: tapped.millisecondsSinceEpoch,
      message: message,
    ));
    final had = flush || state.sentQuestions.contains(question);
    final hadTask = flush || state.decidedTasks.contains(message['id']);
    Future<void>? stored;
    // Written at the tap: a lock during the send loses nothing.
    if (kept && epoch != null && !flush) {
      stored = drafts.putOut(record(epoch, 0), tapped);
      // The newest wish per question, task or mock counts: an older waiting one goes.
      final mockEntry = kind == 'talk' ? _mockOf(message) : null;
      final answers = <AdminAnswer>[];
      for (final a in state.answers) {
        // A Resend of the same message replaces its line.
        if (a.upSeq == 0 && a.message['answer_id'] == message['answer_id']) {
          continue;
        }
        if (a.upSeq == 0 &&
            !_inFlight.contains(a.message['answer_id']) &&
            ((kind != 'talk' &&
                    a.kind == kind &&
                    a.targetId == message['id']) ||
                (mockEntry != null &&
                    a.kind == 'talk' &&
                    _mockOf(a.message)?.id == mockEntry.id))) {
          unawaited(drafts.updateOut('${a.message['answer_id']}', (_) => null));
        } else {
          answers.add(a);
        }
      }
      // Sending from the tap, on screen and in the stored record (row 0 = not taken yet).
      state = state.copyWith(
        answers: [
          ...answers,
          AdminAnswer(epoch: epoch, upSeq: 0, message: message, sentAt: tapped),
        ],
        sentQuestions: question == null
            ? state.sentQuestions
            : {...state.sentQuestions, question},
      );
      if (question != null) mark(epoch, 0);
    }
    // One conversation sends one after the other, the oldest first.
    if (kind == 'talk' &&
        !flush &&
        epoch != null &&
        state.answers.any(
          (a) =>
              a.upSeq == 0 &&
              a.status == AdminAnswerStatus.sending &&
              a.kind == 'talk' &&
              a.conv == message['conv'] &&
              a.message['answer_id'] != message['answer_id'],
        )) {
      _hold(message['answer_id']);
      unawaited(Future(_flushWaiting));
      return null;
    }
    _inFlight.add(message['answer_id']);
    final Result<AdminSentRef?> r;
    try {
      // A retry after the direct road gave no answer takes the other one.
      final silent =
          _silentUntil?.isAfter(ref.read(adminClockProvider)()) ?? false;
      r = await (flush && silent && repo is AdminOtherRoad
          ? (repo as AdminOtherRoad).sendByCloud(message)
          : repo.send(message));
    } finally {
      _inFlight.remove(message['answer_id']);
    }
    // A slow send: the wait for the result starts when the message went out.
    final now = ref.mounted ? ref.read(adminClockProvider)() : tapped;
    final since = now.difference(tapped) < adminAnswerWait ? tapped : now;
    // A refused sequence number made the repository forget the key: show the Link screen again.
    if (r case Err(failure: DeniedFailure()) when _lockCount == lockedAt) {
      await _apply(await repo.status(), lockedAt);
    }
    // A new link meanwhile: nothing of this send comes back to the screen.
    // A refusal still runs below: it only removes. "Not the owner" wipes the
    // drafts but not this list, so the waiting entry is dropped here.
    if (r is Ok && ref.mounted && _clears != clears) {
      _dropPending(message['answer_id']);
      return null;
    }
    switch (r) {
      case Err(:final failure):
        // No connection, time-out or a busy server: it waits and goes again by itself.
        if (kept &&
            epoch != null &&
            failure is NetworkFailure &&
            // Already waiting: a sleeping computer or a rate limit refuses nothing.
            (failure.retryable ||
                failure.reason == 'rate' ||
                (flush && failure.reason == 'door')) &&
            ref.mounted &&
            _wipeCount == wipedAt) {
          await stored;
          // Not stored on the phone: the text stays in its box.
          if (await drafts.hasOut(answerId)) {
            if (!flush) {
              if (failure.reason == 'silent') {
                _silentUntil = ref
                    .read(adminClockProvider)()
                    .add(const Duration(minutes: 1));
              }
              // Stored as waiting again, also after an earlier accepted send.
              unawaited(drafts.updateOut(answerId, (_) => record(epoch, 0)));
              _backOff(_laneOf(message), failure.retryAfter);
              _hold(message['answer_id']);
            }
            if (ref.mounted && _lockCount == lockedAt) {
              if (kind == 'task') {
                state = state.copyWith(
                  decidedTasks: {
                    ...state.decidedTasks,
                    message['id'] as String,
                  },
                );
              }
              _schedule();
            }
            return flush ? failure : null;
          }
        }
        // Refused: the line says "Not sent" with the reason and Resend (a mock
        // line has no box, so also when nothing could be stored).
        // A clear no of the server; a road that gave no answer is not one.
        final refused =
            failure is DeniedFailure ||
            (failure is NetworkFailure &&
                !failure.retryable &&
                failure.reason == null &&
                failure.message == failureStrings.failServer);
        // A Resend of a line the computer had refused: that line stays as it is.
        final accepted =
            ref.mounted &&
            state.answers.any(
              (a) =>
                  a.upSeq != 0 &&
                  a.message['answer_id'] == message['answer_id'],
            );
        if (flush ||
            (kept &&
                epoch != null &&
                !accepted &&
                // Not after an unlink: nothing of it stays on the phone.
                ref.mounted &&
                state.gate == AdminGate.ready &&
                (_mockOf(message) != null ||
                    (refused && kind != 'task' && _lockCount == lockedAt)))) {
          await stored;
          // Not stored on the phone: the text stays in its box.
          if (flush ||
              _mockOf(message) != null ||
              await drafts.hasOut(answerId)) {
            if (ref.mounted && _wipeCount == wipedAt) {
              _refuse(message, switch (failure) {
                DeniedFailure() => AdminRefusal.denied,
                _ when failure.message == failureStrings.failServer =>
                  AdminRefusal.server,
                _ => null,
              });
            }
            return failure;
          }
        }
        unawaited(
          drafts.updateOut(answerId, (r) => r.sent.upSeq == 0 ? null : r),
        );
        if (ref.mounted && kept && _wipeCount == wipedAt) {
          _dropPending(message['answer_id']);
        }
        if (kind == 'task' && !hadTask && ref.mounted) {
          state = state.copyWith(
            decidedTasks: {...state.decidedTasks}..remove(message['id']),
          );
        }
        if (ref.mounted && question != null && _wipeCount == wipedAt) {
          unawaited(ref.read(adminDraftsProvider).unmarkSent(question));
          _dropPending(message['answer_id']);
          if (!had) {
            state = state.copyWith(
              sentQuestions: {...state.sentQuestions}..remove(question),
            );
          }
        }
        return failure;
      case Ok(value: final sent):
        // A success ends the back-off of its lane.
        _delay.remove(_laneOf(message));
        // A waiting mock line marks the mock only once it has really left.
        final mock = flush ? _mockOf(message) : null;
        if (mock != null && ref.mounted && _wipeCount == wipedAt) {
          final files = ref.read(adminFilesProvider.notifier);
          unawaited(
            message['text'] == adminMockApprovalText(mock.mock!, mock.version)
                ? files.markApproved(mock.id, approvalId: answerId)
                : files.markTakenBack(
                    mock.id,
                    listed: adminMockUpTo(
                      mock,
                      state.snapshot.dashboard?.mockApproved ?? const {},
                    ),
                  ),
          );
        }
        // A question or task has its own kept record or the computer's list.
        if (kept) {
          unawaited(
            drafts.updateOut(
              answerId,
              (_) => kind == 'talk' && sent != null
                  ? record(sent.epoch, sent.upSeq)
                  : null,
            ),
          );
        }
        if (ref.mounted &&
            (kind == 'talk' || kind == 'task') &&
            _wipeCount == wipedAt) {
          _dropPending(message['answer_id']);
        }
        if (sent != null && (!track || message['kind'] == 'read')) {
          _noResult.add('${sent.epoch}:${sent.upSeq}');
        }
        // Also when locked meanwhile: the answer is on its way. Not after a wipe.
        if (ref.mounted && question != null && _wipeCount == wipedAt) {
          if (sent != null) {
            mark(sent.epoch, sent.upSeq);
          } else {
            unawaited(ref.read(adminDraftsProvider).unmarkSent(question));
          }
          _dropPending(message['answer_id']);
        }
        // Locked or wiped meanwhile: the plain message must not come back into memory.
        if (ref.mounted && _lockCount == lockedAt) {
          _lastSendAt = ref.read(adminClockProvider)();
          if (track) _track(message, sent, at: since);
          _schedule(); // switch to the fast rate now
        } else if (ref.mounted &&
            (question != null || kind == 'talk') &&
            sent != null &&
            _unlocked &&
            _wipeCount == wipedAt) {
          // Locked and opened again before the send returned.
          _track(message, sent, at: since);
          _schedule();
        }
        return null;
    }
  }

  /// Waiting messages of one conversation, question or task share their retry time.
  String _laneOf(Map<String, Object?> message) =>
      '${message['conv'] ?? message['id'] ?? ''}';

  /// Marks a waiting message as not sent; a refused question or task is open again.
  void _refuse(Map<String, Object?> message, [AdminRefusal? refusal]) {
    final answers = [...state.answers];
    final i = answers.indexWhere(
      (a) => a.message['answer_id'] == message['answer_id'],
    );
    if (i >= 0) {
      answers[i] = answers[i].copyWith(
        status: AdminAnswerStatus.notSent,
        code: AdminAnswerCode.badRequest,
        refusal: refusal,
      );
    }
    final id = message['id'];
    state = state.copyWith(
      answers: answers,
      sentQuestions: message['kind'] == 'question'
          ? ({...state.sentQuestions}..remove(id))
          : state.sentQuestions,
      decidedTasks: message['kind'] == 'task'
          ? ({...state.decidedTasks}..remove(id))
          : state.decidedTasks,
    );
    final drafts = ref.read(adminDraftsProvider);
    unawaited(
      drafts.updateOut(
        '${message['answer_id']}',
        (r) => AdminOutRecord(
          r.sent,
          code: AdminAnswerCode.badRequest.name,
          refusal: refusal?.name,
        ),
      ),
    );
    if (message['kind'] == 'question') unawaited(drafts.unmarkSent('$id'));
  }

  /// Sets the wait of a lane: 2, 5, 10, 30 s, then doubled up to 5 min, or the server's longer wait.
  void _backOff(String lane, Duration? server) {
    final last = _delay[lane];
    // The first retries come quickly: the road may only have blinked.
    var next = switch (last?.inSeconds) {
      null => const Duration(seconds: 2),
      2 => const Duration(seconds: 5),
      5 => const Duration(seconds: 10),
      10 => const Duration(seconds: 30),
      _ => last! * 2,
    };
    if (next > const Duration(minutes: 5)) next = const Duration(minutes: 5);
    _delay[lane] = next;
    final wait = server != null && server > next ? server : next;
    _retryAfter[lane] = ref.read(adminClockProvider)().add(wait);
    // The retry does not depend on a read: on a silent road the reads hang too.
    _retryTimer?.cancel();
    _retryTimer = Timer(wait, () {
      if (!ref.mounted) return;
      _retryAfter.remove(lane);
      unawaited(_flushWaiting());
    });
  }

  /// Sends what waits, oldest first; a conversation that fails waits, the others go on.
  Future<void> _flushWaiting() async {
    if (_flushing || !_unlocked || state.gate != AdminGate.ready) return;
    unawaited(ref.read(adminFilesProvider.notifier).flushWaiting());
    _flushing = true;
    try {
      final lockedAt = _lockCount;
      bool waits(AdminAnswer a) =>
          a.upSeq == 0 && a.status == AdminAnswerStatus.sending;
      final waiting = [
        for (final a in state.answers)
          if (waits(a) && !_inFlight.contains(a.message['answer_id'])) a,
      ]..sort((a, b) => a.sentAt.compareTo(b.sentAt));
      // Order: nothing overtakes a send of the same conversation that is still out.
      final stuck = <String>{
        for (final a in state.answers)
          if (waits(a) && _inFlight.contains(a.message['answer_id']))
            _laneOf(a.message),
      };
      for (final a in waiting) {
        if (!ref.mounted || _lockCount != lockedAt) return;
        final lane = _laneOf(a.message);
        final now = ref.read(adminClockProvider)();
        if (stuck.contains(lane) ||
            (_retryAfter[lane]?.isAfter(now) ?? false) ||
            !state.answers.contains(a)) {
          continue;
        }
        // A message kept past its time is not sent any more.
        if (now.difference(a.sentAt) > adminOutKeep) {
          _refuse(a.message);
          continue;
        }
        if (!ref.read(adminSendLogProvider).takeAuto(now)) return;
        final failure = await _send(a.message, flush: true);
        if (!ref.mounted || _lockCount != lockedAt) return;
        if (state.answers.any(
          (x) => waits(x) && x.message['answer_id'] == a.message['answer_id'],
        )) {
          stuck.add(lane);
          _backOff(lane, failure is NetworkFailure ? failure.retryAfter : null);
        }
      }
    } finally {
      _flushing = false;
    }
  }

  /// A message whose own row the computer now shows (its aid) has arrived: the kept record and the waiting line go.
  void _settleByRows() {
    final seen = {for (final m in state.snapshot.messages) ?m.aid};
    if (seen.isEmpty) return;
    final done = [
      for (final a in state.answers)
        if (a.kind == 'talk' && seen.contains(a.message['answer_id'])) a,
    ];
    if (done.isEmpty) return;
    state = state.copyWith(
      answers: [
        for (final a in state.answers)
          if (!done.contains(a)) a,
      ],
    );
    for (final a in done) {
      unawaited(
        ref
            .read(adminDraftsProvider)
            .updateOut('${a.message['answer_id']}', (_) => null),
      );
    }
  }

  /// True while a talk line with this text still waits on the phone.
  bool talkWaits(String text, String? conv) => state.answers.any(
    (a) =>
        a.kind == 'talk' &&
        a.upSeq == 0 &&
        a.status == AdminAnswerStatus.sending &&
        a.conv == conv &&
        a.message['text'] == text,
  );

  /// The mock whose approval or take-back line this message is, or null.
  AdminFileEntry? _mockOf(Map<String, Object?> message) {
    final text = message['text'];
    if (text is! String || !adminIsMockLine(text)) return null;
    for (final e in ref.read(adminFilesProvider)) {
      final mock = e.mock;
      if (mock == null || e.conv != message['conv']) continue;
      if (text == adminMockApprovalText(mock, e.version) ||
          text == adminMockTakeBackText(mock, e.version)) {
        return e;
      }
    }
    return null;
  }

  /// Marks the waiting entry of one send as one that could not leave.
  void _hold(Object? answerId) {
    if (!ref.mounted) return;
    state = state.copyWith(
      answers: [
        for (final a in state.answers)
          a.message['answer_id'] == answerId ? a.copyWith(held: true) : a,
      ],
    );
  }

  /// Removes the not-yet-taken entry of one send.
  void _dropPending(Object? answerId) {
    state = state.copyWith(
      answers: [
        for (final a in state.answers)
          if (!(a.upSeq == 0 &&
              a.message['answer_id'] == answerId &&
              a.status == AdminAnswerStatus.sending))
            a,
      ],
    );
  }

  /// Records what was just sent so the card shows as waiting.
  void _track(
    Map<String, Object?> message,
    AdminSentRef? sent, {
    DateTime? at,
  }) {
    if (message['kind'] == 'read') return; // a read note shows no waiting card
    final kind = message['kind'];
    final id = message['id'] as String?;
    var questions = state.sentQuestions;
    var tasks = state.decidedTasks;
    if (kind == 'question' && id != null) questions = {...questions, id};
    if (kind == 'task' && id != null) tasks = {...tasks, id};
    var answers = state.answers;
    if (sent != null &&
        !answers.any((a) => a.epoch == sent.epoch && a.upSeq == sent.upSeq)) {
      answers = [
        ...answers,
        AdminAnswer(
          epoch: sent.epoch,
          upSeq: sent.upSeq,
          message: message,
          sentAt: at ?? ref.read(adminClockProvider)(),
        ),
      ];
    }
    state = state.copyWith(
      sentQuestions: questions,
      decidedTasks: tasks,
      answers: answers,
    );
  }

  /// Tells the computer the owner read [conv] up to [upto] (the computer's own message time, never the phone clock). Only when [upto] is newer than what the computer, this phone and the pending mark already know. The mark stays pending when the send fails and is re-sent on a later poll tick; the local read state rises only after a successful send. Null = nothing to send or sent, else why not.
  Future<Failure?> markConversationRead(AdminConversation conv, int upto) {
    final known = state.readUpto[conv.id] ?? 0;
    final base = conv.seen > known ? conv.seen : known;
    if (upto <= base || upto <= (_pendingRead[conv.id] ?? 0)) {
      return Future.value();
    }
    _pendingRead[conv.id] = upto;
    // Read at once on screen; the pending mark is re-sent until it succeeds.
    state = state.copyWith(readUpto: {...state.readUpto, conv.id: upto});
    return _sendRead(conv.id, upto);
  }

  Future<Failure?> _sendRead(String conv, int upto) async {
    final lockedAt = _lockCount;
    final f = await _send({
      'answer_id': _newAnswerId(),
      'kind': 'read',
      'conv': conv,
      'upto': upto,
    });
    if (f != null || !ref.mounted || _lockCount != lockedAt) return f;
    if (_pendingRead[conv] == upto) _pendingRead.remove(conv);
    if (upto > (state.readUpto[conv] ?? 0)) {
      state = state.copyWith(readUpto: {...state.readUpto, conv: upto});
    }
    return null;
  }

  /// Pins or unpins [conv] on the computer. The owner sees the new state at once (pinOverride); a failed send puts it back. Null = sent, else why not. The computer's answer (and the snapshot) confirm it later.
  Future<Failure?> setConversationPinned(String conv, bool pinned) async {
    final lockedAt = _lockCount;
    state = state.copyWith(pinOverride: {...state.pinOverride, conv: pinned});
    final f = await _send({
      'answer_id': _newAnswerId(),
      'kind': 'pin',
      'conv': conv,
      'pinned': pinned,
    });
    if (f != null && ref.mounted && _lockCount == lockedAt) {
      state = state.copyWith(pinOverride: {...state.pinOverride}..remove(conv));
    }
    return f;
  }

  /// Sends one command whose target state the owner sees at once ([key] in cmdOverride); a failed send puts it back. Null = sent, else why not.
  Future<Failure?> _sendCmd(
    String key,
    bool on,
    Map<String, Object?> message,
  ) async {
    final lockedAt = _lockCount;
    state = state.copyWith(cmdOverride: {...state.cmdOverride, key: on});
    final f = await _send({'answer_id': _newAnswerId(), ...message});
    if (f != null && ref.mounted && _lockCount == lockedAt) {
      state = state.copyWith(cmdOverride: {...state.cmdOverride}..remove(key));
    }
    return f;
  }

  /// Closes ([done] true) or reopens ([done] false) [conv] on the computer (the target state, never a toggle). Null = sent, else why not.
  Future<Failure?> setConversationDone(String conv, bool done) => _sendCmd(
    'done:$conv',
    done,
    {'kind': 'done', 'conv': conv, 'done': done},
  );

  /// Renames [conv] on the computer to [title] (already trimmed and checked by the caller). Sends {kind: conv_rename, conv, title}, then waits up to [adminTalkWait] for the computer's result. failure = could not send; refused = the computer said no (code); both null = ok or no result in time (the new title arrives with the next snapshot).
  Future<({Failure? failure, AdminAnswerCode? refused})> renameConversation(
    String conv,
    String title,
  ) async {
    final aid = _newAnswerId();
    final done = Completer<void>();
    _talkWaiters[aid] = done;
    final f = await _send({
      'answer_id': aid,
      'kind': 'conv_rename',
      'conv': conv,
      'title': title,
    });
    if (f == null) await done.future.timeout(adminTalkWait, onTimeout: () {});
    _talkWaiters.remove(aid);
    if (f != null || !ref.mounted) return (failure: f, refused: null);
    final a = state.answers
        .where((a) => a.message['answer_id'] == aid)
        .firstOrNull;
    final refused = a != null && a.status == AdminAnswerStatus.notSent
        ? (a.code ?? AdminAnswerCode.badRequest)
        : null;
    return (failure: null, refused: refused);
  }

  /// Turns the computer switch [name] (eco, focus or ultra) on or off (the target state, never a toggle). Null = sent, else why not.
  Future<Failure?> setSwitch(String name, bool on) => _sendCmd(
    'switch:$name',
    on,
    {'kind': 'switch', 'switch': name, 'on': on},
  );

  /// Sends the owner's answer to one question; the card then shows as waiting.
  Future<Failure?> answerQuestion(String id, String answer) {
    return _sendTapped({
      'answer_id': _newAnswerId(),
      'kind': 'question',
      'id': id,
      'answer': answer,
    });
  }

  /// Go (true) or Discard (false) for one task; the task then leaves the list.
  Future<Failure?> decideTask(String id, {required bool go}) {
    return _send({
      'answer_id': _newAnswerId(),
      'kind': 'task',
      'id': id,
      'decision': go ? 'go' : 'discard',
    });
  }

  /// Asks the computer for the whole history of [conv]: not while one request is pending, not when the computer already answered (hist_at set) and this phone holds at least the hist_n messages it sent. The conversation shows a loading line until the answer arrives or [adminHistWait] passes. Null = sent or nothing to ask, else why not.
  Future<Failure?> requestHistory(String conv) async {
    if (state.histPending.contains(conv)) return null;
    final c = state.snapshot.conversations
        .where((c) => c.id == conv)
        .firstOrNull;
    if (c == null) return null;
    final held = state.snapshot.messages.where((m) => m.conv == conv).length;
    if (c.histAt > 0 && held >= c.histN) return null;
    _histBase[conv] = c.histAt;
    state = state.copyWith(histPending: {...state.histPending, conv});
    _histTimers[conv] = Timer(adminHistWait, () => _histDone(conv));
    final f = await _send({
      'answer_id': _newAnswerId(),
      'kind': 'history',
      'conv': conv,
    });
    if (f != null) _histDone(conv);
    return f;
  }

  void _histDone(String conv) {
    _histTimers.remove(conv)?.cancel();
    _histBase.remove(conv);
    if (ref.mounted) {
      state = state.copyWith(histPending: {...state.histPending}..remove(conv));
    }
  }

  /// The pending history requests that [snap] has not answered yet (an answer carries a newer hist_at than when asked).
  Set<String> _histStillPending(AdminSnapshot snap) {
    if (state.histPending.isEmpty) return state.histPending;
    final left = {...state.histPending};
    for (final c in snap.conversations) {
      if (left.contains(c.id) && c.histAt > (_histBase[c.id] ?? 0)) {
        left.remove(c.id);
        _histTimers.remove(c.id)?.cancel();
        _histBase.remove(c.id);
      }
    }
    return left;
  }

  /// "Talk in the Box": asks the computer to open the conversation about the manager question [id] and waits up to [adminTalkWait] for its result. True = the computer said ok (when it names a conversation, [AdminPanelsState.talkOpenConv] is set so the Talk tab opens it); false = not sent, refused or no result in time.
  Future<bool> talkAboutQuestion(String id) async {
    final aid = _newAnswerId();
    final done = Completer<void>();
    _talkWaiters[aid] = done;
    final f = await _send({'answer_id': aid, 'kind': 'talk_about', 'id': id});
    if (f == null) await done.future.timeout(adminTalkWait, onTimeout: () {});
    _talkWaiters.remove(aid);
    if (f != null || !ref.mounted) return false;
    final a = state.answers
        .where((a) => a.message['answer_id'] == aid)
        .firstOrNull;
    if (a == null || a.status != AdminAnswerStatus.sent) return false;
    final conv = a.resultConv;
    if (conv != null) {
      state = state.copyWith(talkOpenConv: conv);
      _talkOpenTimer?.cancel();
      _talkOpenTimer = Timer(adminTalkWait, clearTalkOpen);
    }
    return true;
  }

  /// Asks the Talk tab to open conversation [conv] (the "From c-NN" link); no server call.
  void openTalkConv(String conv) => openTalkConversation(conv);

  /// Opens [id] in the Talk tab (a tapped admin notification); forgotten after [adminTalkWait] like the one [talkAbout] sets.
  void openTalkConversation(String id) {
    state = state.copyWith(talkOpenConv: id);
    _talkOpenTimer?.cancel();
    _talkOpenTimer = Timer(adminTalkWait, clearTalkOpen);
  }

  /// The Talk tab opened [AdminPanelsState.talkOpenConv] (or gave up): forget it.
  void clearTalkOpen() {
    _talkOpenTimer?.cancel();
    if (ref.mounted && state.talkOpenConv != null) {
      state = state.copyWith(clearTalkOpenConv: true);
    }
  }

  /// One message from the owner to the manager, into [conv] when one is open.
  Future<Failure?> sendTalk(
    String text, {
    String? conv,
    AdminMockAbout? about,
    String? answerId,
  }) => _sendTapped({
    'answer_id': answerId ?? _newAnswerId(),
    'kind': 'talk',
    'text': text,
    'conv': ?conv,
    'about': ?about?.toJson(),
  });

  /// A first send: reason 'shown' when the message now stands on screen as
  /// "Not sent" (see [adminUnshown]). A mock line returns why.
  Future<Failure?> _sendTapped(Map<String, Object?> message) async {
    final f = await _send(message);
    final shown =
        f != null &&
        ref.mounted &&
        _mockOf(message) == null &&
        state.answers.any(
          (a) =>
              a.message['answer_id'] == message['answer_id'] &&
              a.status == AdminAnswerStatus.notSent,
        );
    return shown ? NetworkFailure(f.message, reason: 'shown') : f;
  }

  /// Sends one file pointer sealed like any up message. Never tracked in the answers list: the pointer holds the file key, and a retry must seal a NEW pointer (new key, new path).
  Future<Failure?> sendFilePointer(Map<String, Object?> pointer) =>
      _send({'answer_id': _newAnswerId(), ...pointer}, track: false);

  /// Sends an answer again with a NEW sequence number (the same answer id; the computer applies it once). [asNewConversation] drops the conversation: the text starts a new one.
  Future<Failure?> retryAnswer(
    AdminAnswer old, {
    bool asNewConversation = false,
  }) async {
    if (old.kind == 'question' && !await _stillAsked(old.targetId)) {
      if (ref.mounted) {
        state = state.copyWith(
          answers: [
            for (final a in state.answers)
              if (a.message['answer_id'] != old.message['answer_id']) a,
          ],
        );
      }
      return null;
    }
    final message = {...old.message};
    if (asNewConversation) message.remove('conv');
    final f = await _send(message);
    if (f == null && ref.mounted) {
      state = state.copyWith(
        answers: [
          for (final a in state.answers)
            if (!(a.epoch == old.epoch &&
                a.upSeq == old.upSeq &&
                a.message['answer_id'] == old.message['answer_id'] &&
                !(a.upSeq == 0 && a.status == AdminAnswerStatus.sending)))
              a,
        ],
      );
      final mock = _mockOf(message);
      if (mock != null &&
          message['text'] == adminMockApprovalText(mock.mock!, mock.version) &&
          !talkWaits(message['text'] as String, mock.conv)) {
        await ref
            .read(adminFilesProvider.notifier)
            .markApproved(mock.id, approvalId: message['answer_id'] as String);
      }
      if (mock != null &&
          message['text'] == adminMockTakeBackText(mock.mock!, mock.version) &&
          !talkWaits(message['text'] as String, mock.conv)) {
        await ref
            .read(adminFilesProvider.notifier)
            .markTakenBack(
              mock.id,
              listed: adminMockUpTo(
                mock,
                state.snapshot.dashboard?.mockApproved ?? const {},
              ),
            );
      }
    }
    return f;
  }

  /// True only when the question is there and its stored draft was made for this text and options.
  Future<bool> _stillAsked(String? id) async {
    final lockedAt = _lockCount;
    if (id == null) return false;
    final raw = await ref
        .read(adminDraftsProvider)
        .read(adminChoiceDraftKey(id));
    if (!ref.mounted || _lockCount != lockedAt) return false;
    final q = state.snapshot.questions.where((x) => x.id == id).firstOrNull;
    if (q == null) return false;
    final stored = AdminQuestionChoice.tryParse(raw);
    return stored != null && stored.fingerprint == adminQuestionFingerprint(q);
  }

  /// [lockedAt] is [_lockCount] from BEFORE the call that gave [r]: after a lock meanwhile nothing is opened.
  Future<void> _apply(Result<AdminStatus?> r, int lockedAt) async {
    if (!ref.mounted || _lockCount != lockedAt) return;
    switch (r) {
      case Err(:final failure):
        state = state.copyWith(
          gate: AdminGate.failed,
          failure: failure,
          linkBusy: false,
        );
      case Ok(value: null):
        // What the pages above show is wiped: they go, as on a lock.
        if (state.gate == AdminGate.ready) onLocked?.call();
        state = state.copyWith(gate: AdminGate.notOwner, linkBusy: false);
        unawaited(_wipeFiles());
        unawaited(_clearSaved());
      case Ok(value: final s?):
        if (s.phase == AdminLinkPhase.linked) {
          // An answer from before the unlock, or a send during the prompt, opens nothing.
          if (!_unlocked) {
            state = state.copyWith(linkBusy: false);
            return;
          }
          state = state.copyWith(
            gate: AdminGate.ready,
            link: s,
            linkBusy: false,
            clearFailure: true,
          );
          _schedule();
          await _loadSaved(s.epoch, s.rail);
          if (!ref.mounted || _lockCount != lockedAt) return;
          // Not awaited: open() does not wait for the drafts to be read.
          unawaited(_restoreSent());
          await refresh();
        } else {
          if (state.gate == AdminGate.ready) onLocked?.call();
          unawaited(_wipeFiles());
          _resetSync();
          // The link screen only while unlocked (the same rule as "ready").
          if (!_unlocked) {
            state = state.copyWith(linkBusy: false);
            return;
          }
          state = state.copyWith(
            gate: AdminGate.link,
            link: s,
            linkBusy: false,
            clearFailure: true,
          );
          _schedule();
        }
    }
  }

  /// Listens to the server's push only while the screen is open in the foreground and the panels are ready; leaves it otherwise.
  void _syncPush() {
    final want = _foreground && state.gate == AdminGate.ready;
    if (!want) {
      unawaited(_push?.cancel());
      _push = null;
      return;
    }
    if (_push != null || _pushJoining) return;
    _pushJoining = true;
    unawaited(_joinPush(_lockCount));
  }

  Future<void> _joinPush(int lockedAt) async {
    final r = await ref.read(adminPushProvider).listen();
    _pushJoining = false;
    switch (r) {
      case Err():
        return;
      case Ok(value: final stream):
        final s = stream.listen(null);
        if (ref.mounted &&
            _lockCount == lockedAt &&
            _foreground &&
            state.gate == AdminGate.ready) {
          s.onData((_) => unawaited(refresh()));
          _push = s;
        } else {
          unawaited(s.cancel());
        }
    }
  }

  void _schedule() {
    _schedules++;
    _syncPush();
    _timer?.cancel();
    if (!_foreground) return;
    if (state.gate != AdminGate.link &&
        state.gate != AdminGate.ready &&
        !(_bg && state.gate == AdminGate.checking)) {
      return;
    }
    final at = _lastSendAt;
    final fast =
        at != null &&
        ref.read(adminClockProvider)().difference(at) < adminFastPollFor;
    _timer = Timer(
      state.gate == AdminGate.link
          ? adminLinkPollEvery
          : (fast ? adminFastPollEvery : adminPollEvery),
      _tick,
    );
  }

  Future<void> _tick() async {
    if (!ref.mounted || !_foreground) return;
    final mine = _schedules;
    await _retryRead();
    // The panels may have closed during the wait.
    if (!ref.mounted) return;
    if (state.gate == AdminGate.link) {
      await checkLink();
    } else if (state.gate == AdminGate.ready ||
        (_bg && state.gate == AdminGate.checking && !_unlocking)) {
      await refresh();
    }
    if (ref.mounted && mine == _schedules) _schedule();
  }

  /// Re-sends one pending read mark per poll tick, never within 5 s of another send (the server's limit).
  Future<void> _retryRead() async {
    if (_pendingRead.isEmpty || state.gate != AdminGate.ready) return;
    final at = _lastSendAt;
    if (at != null &&
        ref.read(adminClockProvider)().difference(at) <
            const Duration(seconds: 5)) {
      return;
    }
    final e = _pendingRead.entries.first;
    await _sendRead(e.key, e.value);
  }

  /// Why the last direct try did not work; null while the direct way is in use.
  AdminDirectMiss? get directMiss {
    final repo = ref.read(adminPanelsRepositoryProvider);
    return repo is AdminMissRail ? (repo as AdminMissRail).directMiss : null;
  }

  /// The owner tapped the connection icon: the running try ends, the direct road's rest too, and one round starts.
  Future<void> reconnect() async {
    _endRest();
    await _readNow();
  }

  /// The one place that ends the direct road's rest.
  void _endRest() {
    final repo = ref.read(adminPanelsRepositoryProvider);
    if (repo case final AdminRestable r) r.endRest();
  }

  /// One round now, in place of one that is still waiting. One that already applies its rows is left to finish.
  Future<void> _readNow() async {
    if (_busy && !_asking) return;
    if (_openReads >= 3) return;
    state = state.copyWith(conn: AdminConn.connecting);
    _round++;
    _busy = false;
    await refresh();
    // The tick that waits for the replaced read schedules nothing: the rhythm goes on from here.
    if (ref.mounted) _schedule();
  }

  void _stop() {
    _conn.reset();
    _holdTimer?.cancel();
    _holdTimer = null;
    // A later holdForPicker(false) must not lock again (also after dispose).
    _heldPause = false;
    _pickerOpen = false;
    _timer?.cancel();
    _timer = null;
    _foreground = false;
    _screen = false;
    _bg = false;
    _retryTimer?.cancel();
    _silentUntil = null;
    for (final t in _histTimers.values) {
      t.cancel();
    }
    _histTimers.clear();
    _syncPush();
  }
}

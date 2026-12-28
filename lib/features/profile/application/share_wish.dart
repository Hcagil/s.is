import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import '../domain/share_wish.dart';

/// The phone's copy of the wishes; null in tests and previews.
final shareWishStoreProvider = Provider<ShareWishStore?>((_) => null);

/// Every "off" the server has not answered yet, for all share switches.
final shareWishProvider = Provider<ShareWish>((ref) {
  final wish = ShareWish(ref.watch(shareWishStoreProvider));
  ref.listen(sessionControllerProvider, fireImmediately: true, (_, next) {
    final v = next.value;
    if (v is SignedOut || v is Denied || v is Replaced) {
      unawaited(wish.clear());
    }
  });
  return wish;
});

/// Switches whose "off" the server refused with nobody tapping: the privacy
/// page tells the member.
final refusedOffProvider = NotifierProvider<RefusedOff, Set<ShareKind>>(
  RefusedOff.new,
);

class RefusedOff extends Notifier<Set<ShareKind>> {
  @override
  Set<ShareKind> build() {
    // Never for another account.
    ref.watch(currentUserIdProvider);
    return const {};
  }

  void add(Set<ShareKind> kinds) => state = {...state, ...kinds};

  void remove(Set<ShareKind> kinds) {
    if (state.any(kinds.contains)) state = state.difference(kinds);
  }
}

/// Switches off on this phone that the server has not confirmed yet.
final unconfirmedOffProvider = NotifierProvider<UnconfirmedOff, Set<ShareKind>>(
  UnconfirmedOff.new,
);

class UnconfirmedOff extends Notifier<Set<ShareKind>> {
  @override
  Set<ShareKind> build() {
    // Never for another account.
    ref.watch(currentUserIdProvider);
    return const {};
  }

  void set(Set<ShareKind> kinds) {
    if (kinds.length != state.length || !state.containsAll(kinds)) {
      state = {...kinds};
    }
  }
}

final class ShareWish {
  ShareWish(this._store);
  final ShareWishStore? _store;

  String? _userId;
  Set<ShareKind> _off = {};

  // A wish that cannot be read: everything private until a profile load.
  bool _unreadable = false;
  bool _answered = false;

  /// The server answered for this account: an unread wish changes nothing
  /// any more, only what was tapped here counts.
  void answered() => _answered = true;

  /// Grows with every new wish: an answer asked for before it is not fresh.
  int generation = 0;

  final _dropped = <ShareKind>{}; // turned on again while unreadable
  bool _unsaved = false; // memory not yet on the phone
  bool get unreadable => _unreadable;

  Future<Set<ShareKind>> of(String userId) async {
    if (_userId != userId || _unreadable) {
      var broken = false;
      var loaded = <ShareKind>{};
      try {
        loaded = {...?await _store?.load(userId)};
      } catch (_) {
        broken = true;
      }
      if (_userId != userId) {
        _userId = userId;
        _off = loaded;
        _unreadable = broken;
        _answered = false;
        _dropped.clear();
        _unsaved = false;
      } else if (_unreadable && !broken) {
        _off = {..._off, ...loaded.difference(_dropped)};
        _unreadable = false;
        _unsaved = true;
      }
    }
    if (!_unreadable || _answered) return _off;
    return {...ShareKind.values.toSet().difference(_dropped), ..._off};
  }

  /// The wishes really kept, without the stand-in for an unreadable one.
  Future<Set<ShareKind>> kept(String userId) async {
    await of(userId);
    return _off;
  }

  /// False: not on the phone (yet).
  Future<bool> add(String userId, Set<ShareKind> kinds) async {
    await of(userId);
    generation++;
    _dropped.removeAll(kinds);
    _off = {..._off, ...kinds};
    return _write(userId);
  }

  /// Ends the wishes in [gone]; one read since the caller looked stays.
  Future<void> forget(String userId, Set<ShareKind> gone) async {
    await of(userId);
    if (_off.isEmpty && !_unsaved) return;
    _off = _off.difference(gone);
    await _write(userId);
  }

  /// The member tapped "on": his "off" for these is no longer his last word.
  Future<void> drop(String userId, Set<ShareKind> kinds) async {
    generation++;
    _dropped.addAll(kinds);
    await forget(userId, kinds);
  }

  Future<void> clear() async {
    _userId = null;
    _off = {};
    _unreadable = false;
    _answered = false;
    _dropped.clear();
    _unsaved = false;
    try {
      await _store?.clear();
    } catch (_) {}
  }

  /// Reads and writes again what failed before.
  Future<void> flush(String userId) async {
    await of(userId);
    if (_unsaved) await _write(userId);
  }

  Future<bool> _write(String userId) async {
    _unsaved = true;
    // Never over what was not read.
    if (_unreadable) return false;
    try {
      await _store?.save(userId, _off);
      _unsaved = false;
      return true;
    } catch (_) {
      return false; // the wish still counts in memory
    }
  }
}

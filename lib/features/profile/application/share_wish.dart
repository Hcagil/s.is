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
  ref.listen(sessionControllerProvider, (_, next) {
    final v = next.value;
    if (v is SignedOut || v is Denied || v is Replaced) {
      unawaited(wish.clear());
    }
  });
  return wish;
});

final class ShareWish {
  ShareWish(this._store);
  final ShareWishStore? _store;

  String? _userId;
  Set<ShareKind> _off = {};

  /// Grows with every new wish: an answer asked for before it is not fresh.
  int generation = 0;

  Future<Set<ShareKind>> of(String userId) async {
    if (_userId != userId) {
      var loaded = <ShareKind>{};
      try {
        loaded = {...?await _store?.load(userId)};
      } catch (_) {}
      if (_userId != userId) {
        _userId = userId;
        _off = loaded;
      }
    }
    return _off;
  }

  Future<void> add(String userId, Set<ShareKind> kinds) async {
    await of(userId);
    generation++;
    _off = {..._off, ...kinds};
    await _write(userId);
  }

  Future<void> keepOnly(String userId, Set<ShareKind> kinds) async {
    await of(userId);
    if (_off.isEmpty) return;
    _off = _off.intersection(kinds);
    await _write(userId);
  }

  Future<void> clear() async {
    _userId = null;
    _off = {};
    try {
      await _store?.clear();
    } catch (_) {}
  }

  Future<void> _write(String userId) async {
    try {
      await _store?.save(userId, _off);
    } catch (_) {} // the wish still counts in memory
  }
}

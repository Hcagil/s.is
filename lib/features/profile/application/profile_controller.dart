import 'dart:async';
import 'dart:math' show min;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/attachment.dart';
import '../domain/own_profile.dart';
import '../domain/profile_repository.dart';
import '../domain/share_wish.dart';
import 'share_wish.dart';

final profileRepositoryProvider = Provider<ProfileRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// Riverpod 3 would otherwise retry a failed build forever and never settle
/// on an error the screen can show (see chat_controllers.dart).
Duration? _never(int retryCount, Object error) => null;

/// The signed-in member's own profile.
///
/// autoDispose: the session gate stops watching it on sign-out, so the next
/// member to sign in on this phone never sees the previous member's profile.
final ownProfileProvider =
    AsyncNotifierProvider.autoDispose<OwnProfileController, OwnProfile>(
      OwnProfileController.new,
      retry: _never,
    );

class OwnProfileController extends AsyncNotifier<OwnProfile> {
  // Seconds between asks while a value is unknown; the last one repeats.
  static const _askWaits = [30, 60, 120, 240];
  Timer? _timer;
  int _asks = 0;
  bool _asking = false;
  bool _askAgain = false;
  bool _unsure = false;
  // The first server answer with the note unread restarts the retry chain.
  bool _blind = false;
  // "off" being saved right now: a read cannot end these.
  final _sending = <ShareKind>{};
  // An "off" the server never got is sent again at every read that says "on",
  // until it says off or refuses.
  final _refused = <ShareKind>{};
  // "on" being saved: the stored "off" stays until the server takes the "on".
  final _turningOn = <ShareKind>{};

  @override
  Future<OwnProfile> build() async {
    // The profile of whoever is signed in now; a switch loads the new one.
    final uid = ref.watch(currentUserIdProvider);
    _timer?.cancel();
    _asks = 0;
    _unsure = false;
    _blind = false;
    _sending.clear();
    _refused.clear();
    _turningOn.clear();
    ref.onDispose(() => _timer?.cancel());
    // Reconnected: ask again now, not at the next pause.
    final rejoin = ref
        .watch(realtimeRejoinedProvider)
        .listen((_) => retryIfFailed());
    ref.onDispose(rejoin.cancel);
    // Once the profile says the first-run screen is done, the session marker
    // may stand in for the gate on the next cold start.
    listenSelf((_, next) {
      if (next.value?.onboardingDone == true) {
        ref.read(sessionControllerProvider.notifier).markOnboarded();
      }
    });
    final gen = ref.read(shareWishProvider).generation;
    switch (await ref.read(profileRepositoryProvider).load()) {
      case Ok(:final value):
        final shown = await _known(value, gen);
        if (_unsure && ref.mounted) _later();
        if (shown != null) return shown;
        // Answered too late to trust: private, and asked again.
        if (ref.mounted) _later();
        return value.hiding(ShareKind.values.toSet());
      case Err(:final failure):
        // A failed first load is asked again by itself too.
        if (uid != null && ref.mounted) _later();
        throw failure;
    }
  }

  /// The server's row, or null when it is too old to trust or another
  /// account's. A fresh one ends the wishes it agrees with.
  Future<OwnProfile?> _known(OwnProfile row, int gen) async {
    final wish = ref.read(shareWishProvider);
    final me = ref.read(currentUserIdProvider);
    if (gen != wish.generation || (me != null && row.userId != me)) {
      return null;
    }
    // Still on at the server although he turned it off: the wish stays.
    final kept = await wish.kept(row.userId);
    wish.answered();
    // Not read yet: asked again soon; only his own taps count meanwhile.
    final unread = wish.unreadable;
    if (unread && !_blind) {
      _blind = true;
      _asks = 0;
      _timer?.cancel();
    }
    final still = {
      for (final kind in kept)
        if (row.shares(kind) &&
            !_refused.contains(kind) &&
            !_turningOn.contains(kind))
          kind,
    };
    await wish.forget(
      row.userId,
      kept.difference({..._sending, ..._turningOn, ...still}),
    );
    if (!ref.mounted) return null;
    ref.read(unconfirmedOffProvider.notifier).set({
      ..._sending,
      ...still,
      ...kept.intersection(_turningOn),
    });
    // Off at the server now: a refusal not told yet is over.
    ref.read(refusedOffProvider.notifier).remove({
      for (final kind in ShareKind.values)
        if (!row.shares(kind)) kind,
    });
    if (still.isEmpty && !unread) {
      _unsure = false;
      _asks = 0;
      _timer?.cancel();
    } else {
      _unsure = true;
      final again = still.difference(_sending);
      if (again.isNotEmpty) unawaited(_resend(again));
    }
    return row.hiding(await wish.of(row.userId));
  }

  // A save's or a read's row: shown only when _known trusts it.
  Future<void> _take(OwnProfile row, int gen) async {
    final shown = await _known(row, gen);
    if (!ref.mounted) return;
    if (shown == null) {
      unawaited(_ask());
      return;
    }
    state = AsyncData(shown);
    if (_unsure && !(_timer?.isActive ?? false)) _later();
  }

  // The "off" that never arrived, sent again.
  Future<void> _resend(Set<ShareKind> off) async {
    final wish = ref.read(shareWishProvider);
    final repo = ref.read(profileRepositoryProvider);
    final gen = wish.generation;
    _sending.addAll(off);
    final result = await repo.save(
      sharePresence: off.contains(ShareKind.presence) ? false : null,
      shareTyping: off.contains(ShareKind.typing) ? false : null,
      shareLastSeen: off.contains(ShareKind.lastSeen) ? false : null,
    );
    _sending.removeAll(off);
    if (!ref.mounted) return;
    // He tapped meanwhile: asked again, so that switch and server agree.
    if (gen != wish.generation) {
      unawaited(_ask());
      return;
    }
    switch (result) {
      // An answer still saying "on" waits for the next read: a send never
      // starts from a send's own answer.
      case Ok(:final value) when !off.any(value.shares):
        wish.generation++;
        await _take(value, wish.generation);
      case Ok():
        break;
      case Err(:final failure):
        if (failure is! NetworkFailure) {
          _refused.addAll(off);
          ref.read(refusedOffProvider.notifier).add(off);
          unawaited(_ask());
        }
    }
  }

  void _later() {
    _unsure = true;
    _timer?.cancel();
    final wait = _askWaits[min(_asks++, _askWaits.length - 1)];
    _timer = Timer(Duration(seconds: wait), () => unawaited(_ask()));
  }

  // Asks for the real values without clearing the screen.
  Future<void> _ask() async {
    if (_asking) {
      _askAgain = true;
      return;
    }
    _asking = true;
    // What the phone could not store is tried again, server or not.
    final me = ref.read(currentUserIdProvider);
    if (me != null) await ref.read(shareWishProvider).flush(me);
    if (!ref.mounted) return;
    final gen = ref.read(shareWishProvider).generation;
    final result = await ref.read(profileRepositoryProvider).load();
    _asking = false;
    if (!ref.mounted) return;
    // Asked again while this read was out (a later tap): read once more now,
    // this answer may be older than that tap.
    if (_askAgain) {
      _askAgain = false;
      return _ask();
    }
    if (result case Ok(:final value)) {
      final shown = await _known(value, gen);
      if (!ref.mounted) return;
      if (shown != null) {
        state = AsyncData(shown);
        if (!_unsure) return;
      }
    }
    _later();
  }

  Future<void> retry() async {
    state = const AsyncLoading();
    final next = await AsyncValue.guard(build);
    // Signed out during the load: the provider is gone.
    if (ref.mounted) state = next;
  }

  /// Loads again if the last load failed (offline start), and asks again while
  /// a switch is unknown.
  void retryIfFailed() {
    if (state.hasError && !state.isLoading) {
      unawaited(retry());
    } else if (_unsure) {
      unawaited(_ask());
    }
  }

  /// Saves a new name and/or tag. On failure the profile on screen is left
  /// as it was and the reason is returned for the form to show.
  Future<Result<OwnProfile>> save({String? displayName, String? tag}) =>
      _save(displayName: displayName, tag: tag);

  /// Leaves the first-run screen. With no arguments the member keeps the
  /// name from their Google account and the generated tag.
  Future<Result<OwnProfile>> completeOnboarding({
    String? displayName,
    String? tag,
  }) => _save(displayName: displayName, tag: tag, onboardingDone: true);

  Future<Result<OwnProfile>> _save({
    String? displayName,
    String? tag,
    bool? onboardingDone,
    bool? sharePresence,
    bool? shareTyping,
    bool? shareLastSeen,
    bool? shareReadStatus,
    AvatarVisibility? avatarVisibility,
    void Function()? offNotKept,
  }) async {
    final off = <ShareKind>{
      if (sharePresence == false) ShareKind.presence,
      if (shareTyping == false) ShareKind.typing,
      if (shareLastSeen == false) ShareKind.lastSeen,
    };
    final on = <ShareKind>{
      if (sharePresence == true) ShareKind.presence,
      if (shareTyping == true) ShareKind.typing,
      if (shareLastSeen == true) ShareKind.lastSeen,
    };
    final switched = [
      sharePresence,
      shareTyping,
      shareLastSeen,
      shareReadStatus,
    ].any((value) => value != null);
    _refused.removeAll({...off, ...on});
    _turningOn.removeAll(off);
    // He is acting on it: an older refusal is not told any more.
    ref.read(refusedOffProvider.notifier).remove({...off, ...on});
    final wish = ref.read(shareWishProvider);
    // Read now: the provider may be gone after the wait below.
    final repo = ref.read(profileRepositoryProvider);
    final current = state.value;
    if (current != null && off.isNotEmpty) {
      _sending.addAll(off);
      ref.read(unconfirmedOffProvider.notifier).set({
        ...ref.read(unconfirmedOffProvider),
        ..._sending,
      });
      // Counts at once, and is kept on the phone before the request goes out.
      state = AsyncData(current.hiding(off));
      if (!await wish.add(current.userId, off)) offNotKept?.call();
    }
    if (current != null && on.isNotEmpty) {
      _turningOn.addAll(on);
      // A read asked before this tap does not count.
      wish.generation++;
    }
    final gen = wish.generation;
    final result = await repo.save(
      displayName: displayName,
      tag: tag,
      onboardingDone: onboardingDone,
      sharePresence: sharePresence,
      shareTyping: shareTyping,
      shareLastSeen: shareLastSeen,
      shareReadStatus: shareReadStatus,
      avatarVisibility: avatarVisibility,
    );
    _sending.removeAll(off);
    final fresh = gen == wish.generation;
    // shortcut: a second "on" tap whose first one fails keeps the off; tap again.
    final taken = on.intersection(_turningOn);
    _turningOn.removeAll(on);
    if (result is Ok && current != null && taken.isNotEmpty) {
      await wish.drop(current.userId, taken);
    }
    if (!ref.mounted) return result;
    // A read asked before this answer does not say what happened.
    if (switched) wish.generation++;
    switch (result) {
      case Ok(:final value):
        if (fresh) {
          await _take(value, wish.generation);
        } else {
          unawaited(_ask());
        }
      case Err(:final failure):
        if (switched) {
          if (failure is! NetworkFailure) _refused.addAll(off);
          _unsure = true;
          unawaited(_ask());
        }
    }
    return result;
  }

  /// Turns sharing of online status, typing, last seen and/or read status
  /// on or off. [offNotKept] is called at once when an off could not be stored
  /// on the phone.
  Future<Result<OwnProfile>> setSharing({
    bool? presence,
    bool? typing,
    bool? lastSeen,
    bool? readStatus,
    void Function()? offNotKept,
  }) => _save(
    sharePresence: presence,
    shareTyping: typing,
    shareLastSeen: lastSeen,
    shareReadStatus: readStatus,
    offNotKept: offNotKept,
  );

  /// Changes who may see the member's profile picture.
  Future<Result<OwnProfile>> setAvatarVisibility(AvatarVisibility value) =>
      _save(avatarVisibility: value);

  /// Advisory availability for the tag field.
  Future<Result<bool>> checkTag(String tag) =>
      ref.read(profileRepositoryProvider).isTagAvailable(tag);

  /// Uploads [image] as the member's own picture, replacing any previous one.
  Future<Result<OwnProfile>> setAvatar(PickedImage image) async {
    final previous = state.value?.avatarPath;
    final gen = ref.read(shareWishProvider).generation;
    final result = await ref
        .read(profileRepositoryProvider)
        .setAvatar(image, previousPath: previous);
    if (result case Ok(:final value) when ref.mounted) {
      await _take(value, gen);
    }
    return result;
  }

  /// Clears the member's picture.
  Future<Result<OwnProfile>> removeAvatar() async {
    final previous = state.value?.avatarPath;
    if (previous == null) return Ok(state.requireValue);
    final gen = ref.read(shareWishProvider).generation;
    final result = await ref
        .read(profileRepositoryProvider)
        .removeAvatar(previous);
    if (result case Ok(:final value) when ref.mounted) {
      await _take(value, gen);
    }
    return result;
  }
}

/// Tells the server which language the app shows, once per start and whenever it changes
/// (the family key is the language code). Watched by the signed-in gate, so it runs after sign-in
/// and never for a signed-out phone. A failure is silent; the next start tries again.
final appLanguageSyncProvider = FutureProvider.autoDispose.family<void, String>(
  (ref, code) async {
    await ref.read(profileRepositoryProvider).setAppLanguage(code);
  },
);

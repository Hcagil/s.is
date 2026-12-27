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
  bool _unsure = false;
  // "off" being saved right now: a read cannot end these.
  final _sending = <ShareKind>{};

  @override
  Future<OwnProfile> build() async {
    // The profile of whoever is signed in now; a switch loads the new one.
    final uid = ref.watch(currentUserIdProvider);
    _timer?.cancel();
    _asks = 0;
    _unsure = false;
    _sending.clear();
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
        return _known(value, gen);
      case Err(:final failure):
        // A failed first load is asked again by itself too.
        if (uid != null && ref.mounted) _later();
        throw failure;
    }
  }

  /// The server's row. Asked after the last wish, it ends the wishes.
  Future<OwnProfile> _known(OwnProfile row, int gen) async {
    final wish = ref.read(shareWishProvider);
    if (gen == wish.generation) {
      _unsure = false;
      _asks = 0;
      _timer?.cancel();
      await wish.keepOnly(row.userId, {..._sending});
    }
    return row.hiding(await wish.of(row.userId));
  }

  void _later() {
    _unsure = true;
    _timer?.cancel();
    final wait = _askWaits[min(_asks++, _askWaits.length - 1)];
    _timer = Timer(Duration(seconds: wait), () => unawaited(_ask()));
  }

  // Asks for the real values without clearing the screen.
  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final gen = ref.read(shareWishProvider).generation;
    final result = await ref.read(profileRepositoryProvider).load();
    _asking = false;
    if (!ref.mounted) return;
    if (result case Ok(:final value)) {
      final shown = await _known(value, gen);
      if (!ref.mounted) return;
      state = AsyncData(shown);
      if (!_unsure) return;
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
  }) async {
    final off = <ShareKind>{
      if (sharePresence == false) ShareKind.presence,
      if (shareTyping == false) ShareKind.typing,
      if (shareLastSeen == false) ShareKind.lastSeen,
    };
    final wish = ref.read(shareWishProvider);
    // Read now: the provider may be gone after the wait below.
    final repo = ref.read(profileRepositoryProvider);
    final current = state.value;
    if (current != null && off.isNotEmpty) {
      _sending.addAll(off);
      // Counts at once, and is kept on the phone before the request goes out.
      state = AsyncData(current.hiding(off));
      await wish.add(current.userId, off);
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
    if (!ref.mounted) return result;
    if (result case Ok(:final value)) {
      final shown = await _known(value, gen);
      if (ref.mounted) state = AsyncData(shown);
    } else if ([
      sharePresence,
      shareTyping,
      shareLastSeen,
      shareReadStatus,
    ].any((on) => on != null)) {
      // A read asked before this failure does not say what happened.
      wish.generation++;
      _unsure = true;
      unawaited(_ask());
    }
    return result;
  }

  /// Turns sharing of online status, typing, last seen and/or read status
  /// on or off.
  Future<Result<OwnProfile>> setSharing({
    bool? presence,
    bool? typing,
    bool? lastSeen,
    bool? readStatus,
  }) => _save(
    sharePresence: presence,
    shareTyping: typing,
    shareLastSeen: lastSeen,
    shareReadStatus: readStatus,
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
      final shown = await _known(value, gen);
      if (ref.mounted) state = AsyncData(shown);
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
      final shown = await _known(value, gen);
      if (ref.mounted) state = AsyncData(shown);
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

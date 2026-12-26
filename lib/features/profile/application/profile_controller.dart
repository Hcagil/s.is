import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../chat/domain/attachment.dart';
import '../domain/own_profile.dart';
import '../domain/profile_repository.dart';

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
  @override
  Future<OwnProfile> build() async {
    // The profile of whoever is signed in now; a switch loads the new one.
    ref.watch(currentUserIdProvider);
    // Once the profile says the first-run screen is done, the session marker
    // may stand in for the gate on the next cold start.
    listenSelf((_, next) {
      if (next.value?.onboardingDone == true) {
        ref.read(sessionControllerProvider.notifier).markOnboarded();
      }
    });
    return switch (await ref.read(profileRepositoryProvider).load()) {
      Ok(:final value) => value,
      Err(:final failure) => throw failure,
    };
  }

  Future<void> retry() async {
    state = const AsyncLoading();
    final next = await AsyncValue.guard(build);
    // Signed out during the load: the provider is gone.
    if (ref.mounted) state = next;
  }

  /// Loads again if the last load failed (offline start).
  void retryIfFailed() {
    if (state.hasError && !state.isLoading) unawaited(retry());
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
    final result = await ref
        .read(profileRepositoryProvider)
        .save(
          displayName: displayName,
          tag: tag,
          onboardingDone: onboardingDone,
          sharePresence: sharePresence,
          shareTyping: shareTyping,
          shareLastSeen: shareLastSeen,
          shareReadStatus: shareReadStatus,
          avatarVisibility: avatarVisibility,
        );
    if (result case Ok(:final value) when ref.mounted) {
      state = AsyncData(value);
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
    final result = await ref
        .read(profileRepositoryProvider)
        .setAvatar(image, previousPath: previous);
    if (result case Ok(:final value) when ref.mounted) {
      state = AsyncData(value);
    }
    return result;
  }

  /// Clears the member's picture.
  Future<Result<OwnProfile>> removeAvatar() async {
    final previous = state.value?.avatarPath;
    if (previous == null) return Ok(state.requireValue);
    final result = await ref
        .read(profileRepositoryProvider)
        .removeAvatar(previous);
    if (result case Ok(:final value) when ref.mounted) {
      state = AsyncData(value);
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

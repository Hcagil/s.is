import 'own_profile.dart';

/// A share switch that this phone acts on by itself. Read ticks are not here:
/// only the server decides them.
enum ShareKind { presence, typing, lastSeen }

/// Where an unanswered "off" is kept on this phone, for one account at a time.
abstract interface class ShareWishStore {
  Future<Set<ShareKind>> load(String userId);
  Future<void> save(String userId, Set<ShareKind> off);
  Future<void> clear();
}

/// This profile with every switch in [off] shown and used as off.
extension HidingProfile on OwnProfile {
  bool shares(ShareKind kind) => switch (kind) {
    ShareKind.presence => sharePresence,
    ShareKind.typing => shareTyping,
    ShareKind.lastSeen => shareLastSeen,
  };

  OwnProfile hiding(Set<ShareKind> off) {
    if (off.isEmpty) return this;
    return OwnProfile(
      userId: userId,
      displayName: displayName,
      tag: tag,
      onboardingDone: onboardingDone,
      sharePresence: sharePresence && !off.contains(ShareKind.presence),
      shareTyping: shareTyping && !off.contains(ShareKind.typing),
      shareLastSeen: shareLastSeen && !off.contains(ShareKind.lastSeen),
      shareReadStatus: shareReadStatus,
      avatarPath: avatarPath,
      avatarVisibility: avatarVisibility,
    );
  }
}

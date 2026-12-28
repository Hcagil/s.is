import 'package:shared_preferences/shared_preferences.dart';

import '../domain/share_wish.dart';

/// [ShareWishStore] over shared_preferences: one list, the account first.
final class SharedPrefsShareWishStore implements ShareWishStore {
  const SharedPrefsShareWishStore();

  static const _key = 'sis.share.off';

  @override
  Future<Set<ShareKind>> load(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key);
    if (raw == null || raw.isEmpty || raw.first != userId) return const {};
    final names = ShareKind.values.asNameMap();
    return {for (final name in raw.skip(1)) ?names[name]};
  }

  @override
  Future<void> save(String userId, Set<ShareKind> off) async {
    final prefs = await SharedPreferences.getInstance();
    final kept = off.isEmpty
        ? await prefs.remove(_key)
        : await prefs.setStringList(_key, [
            userId,
            for (final k in off) k.name,
          ]);
    // A full phone answers false: said, so it is tried again.
    if (!kept) throw StateError('share wish not stored');
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

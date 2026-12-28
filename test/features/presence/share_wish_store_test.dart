import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/profile/data/shared_prefs_share_wish_store.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

void main() {
  const store = SharedPrefsShareWishStore();

  test('a kept wish is read back for its own account only', () async {
    SharedPreferences.setMockInitialValues({});
    await store.save('u1', {ShareKind.presence, ShareKind.typing});
    expect(await store.load('u1'), {ShareKind.presence, ShareKind.typing});
    expect(await store.load('u2'), isEmpty);
    await store.save('u1', {});
    expect(await store.load('u1'), isEmpty);
  });

  test('clear removes it', () async {
    await store.save('u1', {ShareKind.lastSeen});
    await store.clear();
    expect(await store.load('u1'), isEmpty);
  });

  test('nothing stored is no wish', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await store.load('u1'), isEmpty);
  });

  test('an unknown name in the stored list is skipped', () async {
    SharedPreferences.setMockInitialValues({
      'sis.share.off': <String>['u1', 'junk', 'presence'],
    });
    expect(await store.load('u1'), {ShareKind.presence});
  });

  test('an empty stored list is no wish', () async {
    SharedPreferences.setMockInitialValues({'sis.share.off': <String>[]});
    expect(await store.load('u1'), isEmpty);
  });
}

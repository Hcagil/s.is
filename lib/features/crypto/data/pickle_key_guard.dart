import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../chat/data/store/store_key.dart';
import '../../chat/data/store/store_location.dart';
import 'pickle_key.dart';

/// iPhone start-up guard, run BEFORE the message store opens.
/// When the store file exists, its key is saved, but the Olm pickle key is gone from both keychain groups,
/// and the store holds an account pickle, those pickles can never be opened again:
/// the store is set aside (renamed, never deleted); the store key is kept, so a fresh
/// store opens with it and a new pickle key is made when first needed.
/// Without pickles nothing is done (the pickle key is made when first needed).
/// Does nothing without an iOS keychain group, and never throws:
/// any problem leaves everything as it is.
Future<void> guardLostPickleKey({
  required String? group,
  required File file,
  required StoreKey storeKey,
  required PickleKey pickleKey,
}) async {
  if (group == null) return;

  try {
    if (!await file.exists()) return;
    final key = await storeKey.peek();
    if (key == null) return;
    if (await pickleKey.exists()) return;

    var pause = const Duration(milliseconds: 250);
    var waited = Duration.zero;
    bool hasPickles;
    while (true) {
      try {
        hasPickles = _hasPickles(file, key);
        break;
      } on SqliteException catch (e) {
        final busy =
            e.resultCode == SqlError.SQLITE_BUSY ||
            e.resultCode == SqlError.SQLITE_LOCKED;
        if (!busy || waited >= const Duration(seconds: 5)) rethrow;
      }
      await Future<void>.delayed(pause);
      waited += pause;
      pause *= 2;
      if (pause > const Duration(seconds: 2)) {
        pause = const Duration(seconds: 2);
      }
    }

    if (!hasPickles) return;
    // The wait above can take seconds: asked once more before the store is set aside.
    if (await pickleKey.exists()) return;
    // The store key is kept: the new store opens with the same key (the set-aside file stays readable with it until sign-out).
    await setAsideStore(file);
  } on Object {
    return;
  }
}

bool _hasPickles(File file, String key) {
  final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
  try {
    db.execute("PRAGMA key = \"x'$key'\";");
    return db
        .select("SELECT 1 FROM meta WHERE key = 'olm_account' LIMIT 1")
        .isNotEmpty;
  } finally {
    db.close();
  }
}

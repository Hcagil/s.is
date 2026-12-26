import 'dart:typed_data';

/// The actor of a row that is the message itself.
const backupNoActor = '00000000-0000-0000-0000-000000000000';

/// More kinds (a group session key) come later.
enum BackupRowKind { message, reaction }

/// What a saved row is bound to; a row opens only with the same values.
/// actor = who reacted, else backupNoActor.
/// sender = the message's sender, also for a reaction.
/// hash = SHA-256 of the locked text as the server stores it: the message's, or
/// for a reaction the reaction's own.
final class BackupRowBinding {
  const BackupRowBinding({
    required this.owner,
    required this.version,
    required this.chat,
    required this.message,
    required this.sender,
    required this.kind,
    required this.actor,
    required this.hash,
  });

  final String owner;
  final int version;
  final String chat;
  final String message;
  final String sender;
  final BackupRowKind kind;
  final String actor;
  final Uint8List hash;
}

/// Two halves of the backup key: d goes to the person's own cloud, s to the
/// server; each alone says nothing.
final class BackupKeyHalves {
  const BackupKeyHalves({required this.d, required this.s});

  final Uint8List d;
  final Uint8List s;
}

/// keyStore = the phone's key store failed to read, write or delete.
enum BackupFailureKind { other, keyStore }

/// No detail on purpose: never a key or message content.
final class BackupException implements Exception {
  const BackupException([this.kind = BackupFailureKind.other]);

  final BackupFailureKind kind;

  @override
  String toString() => 'BackupException';
}

/// The backup keys on this phone, one per person.
abstract interface class BackupKeyStore {
  /// The key this phone holds for [userId]; null when it holds none. A stored
  /// value that cannot be read throws: never none.
  Future<Uint8List?> read(String userId);

  /// Keeps [key] for [userId]. Never replaces a different key of the same
  /// person (throws [BackupException]); other people's entries stay.
  Future<void> save(String userId, Uint8List key);

  /// Removes [userId]'s entry (account deletion); an unreadable or newer entry
  /// stays and throws.
  Future<void> delete(String userId);

  /// Removes [userId]'s entry only if it holds exactly [key] (a made key the
  /// server refused).
  Future<void> discard(String userId, Uint8List key);

  /// Removes every person's entry, readable or not. It lists the phone's whole
  /// secure storage first, and throws when that listing fails.
  Future<void> eraseAnyPersonsKey();
}

/// Every failure is a [BackupException]; [open] returns the whole content or
/// throws.
abstract interface class BackupCipher {
  Future<Uint8List> makeKey();

  /// The 16-byte name of [key].
  Future<Uint8List> keyId(Uint8List key);
  Future<BackupKeyHalves> split(Uint8List key);
  Future<Uint8List> join(BackupKeyHalves halves);
  Future<Uint8List> textHash(String lockedText);
  Future<Uint8List> lock(
    Uint8List key,
    BackupRowBinding binding,
    Uint8List content,
  );
  Future<Uint8List> open(
    Uint8List key,
    BackupRowBinding binding,
    Uint8List row,
  );
}

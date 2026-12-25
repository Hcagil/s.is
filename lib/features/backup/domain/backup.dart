import 'dart:typed_data';

/// The actor of a row that is the message itself.
const backupNoActor = '00000000-0000-0000-0000-000000000000';

/// More kinds (a group session key) come later.
enum BackupRowKind { message, reaction }

/// What a saved row is bound to; a row opens only with the same values.
/// actor = who reacted, else backupNoActor.
/// hash = SHA-256 of the locked message text as the server stores it.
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

/// No detail on purpose: never a key or message content.
final class BackupException implements Exception {
  const BackupException();

  @override
  String toString() => 'BackupException';
}

/// The backup key on this phone, with its owner.
abstract interface class BackupKeyStore {
  /// The key this phone holds for [userId]; null when it holds none or holds
  /// another person's. A stored value that cannot be read throws: never none.
  Future<Uint8List?> read(String userId);

  /// Keeps [key] for [userId]. Never replaces a different key of the same
  /// person (throws [BackupException]); another person's entry is replaced.
  // Open: what a key meets when another person signs in is the owner's to decide, before the first caller.
  Future<void> save(String userId, Uint8List key);

  /// Removes the key if it belongs to [userId] (account deletion).
  Future<void> delete(String userId);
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

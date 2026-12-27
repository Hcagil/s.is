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

/// The backup keys on this phone, one per person and key id (16 bytes).
abstract interface class BackupKeyStore {
  /// The key of [userId] named [keyId]; null when this phone holds none. A
  /// stored value that cannot be read or does not match throws: never none.
  Future<Uint8List?> read(String userId, Uint8List keyId);

  /// Keeps [key] for [userId] under its own id. Never replaces a different
  /// value (throws [BackupException]).
  Future<void> save(String userId, Uint8List key);

  /// Removes exactly that entry, readable or not (a key the server refused,
  /// account deletion).
  Future<void> delete(String userId, Uint8List keyId);

  /// Removes every person's entry, readable or not. When listing the secure
  /// storage fails, the entries this phone noted are still removed, then it
  /// throws.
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

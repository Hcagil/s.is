import '../../../core/failure.dart';
import 'admin_answer.dart';
import 'admin_item.dart';

/// Where this phone stands in linking with the computer.
enum AdminLinkPhase {
  /// No key on this phone yet, or it was never published.
  unlinked,

  /// Key published; the computer has not published its key yet.
  waiting,

  /// Both keys known: the 60-digit code is shown and the owner has not tapped Matches.
  confirm,

  /// The computer key was confirmed and still is the same.
  linked,

  /// The computer key the phone confirmed earlier is not the one on the server now.
  changed,
}

/// Which way the phone talks to the computer: through the cloud, or straight over the private tunnel.
enum AdminRail { cloud, direct }

/// The link state plus what the Link screen needs.
final class AdminStatus {
  const AdminStatus(
    this.phase, {
    this.code,
    this.epoch = 0,
    this.rail = AdminRail.cloud,
    this.railChanged = false,
    this.road,
    this.computerAgeSec,
  });
  final AdminLinkPhase phase;

  /// The way chosen by this status call; a change means the down numbers start over (the controller asks for a full snapshot).
  final AdminRail rail;

  /// The saved down numbers and row ids belong to the other way: start over with a full snapshot.
  final bool railChanged;

  /// The way [rail] names, held for one whole refresh pass (null = the repository itself).
  final AdminRoad? road;

  /// 60 digits, only in phase confirm.
  final String? code;

  /// The server's key epoch (0 = none yet).
  final int epoch;

  /// Seconds since the computer last worked, as its own server says on the direct road (that server's clock). null = unknown.
  final int? computerAgeSec;

  /// The computer says it is there about every 20 seconds; older than this, nobody there reads messages.
  static const computerGoneAfterSec = 90;

  /// Nobody at the computer reads messages. Unknown (an older computer program) is never gone. Says nothing about [rail].
  bool get computerGone => (computerAgeSec ?? 0) > computerGoneAfterSec;
}

/// What one refresh pass does on one way, so that a change of way in the middle cannot mix the two.
final class AdminRoad {
  AdminRoad.of(
    AdminPanelsRepository repo, {
    Future<Result<AdminSentRef?>> Function(Map<String, Object?>)? send,
  }) : fetch = repo.fetch,
       send = send ?? repo.send,
       lastDownSeq = repo.lastDownSeq,
       saveLastDownSeq = repo.saveLastDownSeq;
  final Future<Result<List<AdminRow>>> Function(int afterId) fetch;
  final Future<Result<AdminSentRef?>> Function(Map<String, Object?>) send;
  final Future<int> Function(int epoch) lastDownSeq;
  final Future<void> Function(int epoch, int seq) saveLastDownSeq;
}

/// One row the computer sent, already opened (null when it could not be opened or is not a known message).
final class AdminRow {
  const AdminRow({
    required this.id,
    required this.epoch,
    required this.seq,
    required this.message,
  });
  final int id;
  final int epoch;
  final int seq;
  final AdminDown? message;
}

enum AdminUnlockResult { ok, noLock, cancelled }

/// Asks the owner to unlock the phone (fingerprint, face or PIN) before the panels open.
abstract interface class AdminUnlock {
  /// [reason] is shown by the system dialog.
  Future<AdminUnlockResult> authenticate(String reason);
}

/// The owner-only panels on the server: linking status, down rows, up messages.
/// A road that leaves a failed door alone for a while, and can be told to try it now.
abstract interface class AdminRestable {
  void endRest();
}

/// Why the last direct try did not happen or failed. A kind only: no name, address or key.
enum AdminDirectWhy { noKey, resting, name, noAnswer, refused }

/// Where one direct try failed.
enum AdminTryStep { noKey, expired, name, connect, tls, timeout, refused }

/// One failed direct try. Never a message, an address or a key.
final class AdminTry {
  const AdminTry(this.step, this.at, {this.ms = 0, this.error, this.number});
  final AdminTryStep step;
  final DateTime at;
  final int ms;
  final String? error;
  final int? number;
}

final class AdminDirectMiss {
  const AdminDirectMiss(this.why, this.at, {this.lastTry});
  final AdminDirectWhy why;
  final DateTime at;

  /// The last real try; a pause is not one.
  final AdminTry? lastTry;
}

/// A road that keeps why it is not direct.
abstract interface class AdminMissRail {
  /// Null while the direct way is in use or nothing was tried.
  AdminDirectMiss? get directMiss;
}

/// Can send past the direct road: for a retry after that road gave no answer.
abstract interface class AdminOtherRoad {
  Future<Result<AdminSentRef?>> sendByCloud(Map<String, Object?> message);
}

abstract interface class AdminPanelsRepository {
  /// null = this account is not the owner (the server returned no row).
  Future<Result<AdminStatus?>> status();

  /// Makes this phone's key pair if none and publishes its public key.
  Future<Result<AdminStatus>> startLink();

  /// The owner tapped Matches on [shownCode]: pins the computer key only if its code (with this phone's key) is exactly [shownCode]; otherwise pins nothing and answers phase `changed` with the new code.
  Future<Result<AdminStatus>> confirmLink(String shownCode);

  /// Down rows after [afterId], opened and checked.
  Future<Result<List<AdminRow>>> fetch(int afterId);

  /// Seals the JSON map as an up message with the next sequence number and sends it; the Ok value says which row it was.
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message);

  /// The highest down sequence this phone applied for [epoch].
  Future<int> lastDownSeq(int epoch);

  /// Saves [seq] as the highest down sequence applied for [epoch].
  Future<void> saveLastDownSeq(int epoch, int seq);

  /// Deletes the key, the pinned key and the counters (sign-out).
  Future<void> forget();
}

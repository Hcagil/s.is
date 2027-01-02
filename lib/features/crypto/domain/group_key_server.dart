import '../../../core/failure.dart';
import 'key_directory.dart';

/// One other member of a group and the keys of the phone they are signed in on (null: none).
typedef GroupMemberPhone = ({String userId, ClaimedKeys? keys});

/// What a phone needs to know before it locks for a group.
final class GroupRoster {
  const GroupRoster({
    required this.lockable,
    required this.locked,
    required this.members,
  });

  /// A locked message may go in now: every signed-in member's app opens it, or the group is [locked] already.
  final bool lockable;

  /// The group takes nothing readable any more.
  final bool locked;
  final List<GroupMemberPhone> members;
}

/// One session key on its way to one phone, locked for it.
final class GroupKeyShare {
  const GroupKeyShare({
    required this.userId,
    required this.identityKey,
    required this.ciphertext,
    required this.olmType,
  });

  final String userId;
  final String identityKey;
  final String ciphertext;
  final int olmType;
}

/// A key waiting on the server for this phone.
final class WaitingGroupKey {
  const WaitingGroupKey({
    required this.sessionId,
    required this.conversationId,
    required this.senderId,
    required this.signingKey,
    required this.signature,
    required this.fromUser,
    required this.ciphertext,
    required this.olmType,
  });

  final String sessionId;
  final String conversationId;

  /// Who made the session; [fromUser] handed its key out and has to be the same person.
  final String senderId;
  final String signingKey;
  final String signature;
  final String fromUser;
  final String ciphertext;
  final int olmType;
}

/// A member's phone asks for the key of [sessionId].
final class GroupKeyRequest {
  const GroupKeyRequest({
    required this.sessionId,
    required this.conversationId,
    required this.senderId,
    required this.userId,
    required this.keys,
    required this.first,
  });

  final String sessionId;
  final String conversationId;
  final String senderId;
  final String userId;
  final ClaimedKeys keys;

  /// The earliest message of the session they may read: the key they get starts there.
  final String first;
}

/// The server side of group keys. It stores keys only locked for one phone each. Nothing throws.
abstract interface class GroupKeyServer {
  Future<Result<GroupRoster>> roster(String conversationId);

  /// Announces this phone's new session together with its [shares]; the same call again changes nothing.
  Future<Result<void>> start({
    required String conversationId,
    required String sessionId,
    required String signature,
    required List<GroupKeyShare> shares,
  });

  /// Hands an announced session's key to more phones.
  Future<Result<void>> share(String sessionId, List<GroupKeyShare> shares);

  /// The keys waiting for this phone, oldest first.
  Future<Result<List<WaitingGroupKey>>> waiting();

  /// These were taken in (or do not open, which makes them worth asking for again): the server forgets them.
  Future<Result<void>> done(List<WaitingGroupKey> keys);

  /// Asks for the keys of [sessionIds].
  Future<Result<void>> want(List<String> sessionIds);

  /// What other phones ask of this one.
  Future<Result<List<GroupKeyRequest>>> requests();
}

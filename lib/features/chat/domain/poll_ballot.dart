import 'dart:convert';

import 'message.dart';
import 'poll.dart';

/// Everything one member says about a locked poll at one moment. A later one replaces it whole: a change, a retraction (no [choices]) and the sender closing the poll are all a new ballot.
final class PollBallot {
  const PollBallot({
    required this.messageId,
    required this.userId,
    required this.seq,
    this.choices = const {},
    this.closed = false,
    this.counted = const {},
  });

  final String messageId;
  final String userId;

  /// Grows with every ballot of this member on this poll, so an older one served late never replaces a newer one.
  final int seq;

  /// Positions of the chosen options, 0 first.
  final Set<int> choices;

  /// The poll is closed for good; only believed from the poll's own sender.
  final bool closed;

  /// With [closed]: the other member's choices the sender counted. Both phones show exactly these, so a vote that crossed the closing cannot leave them with two results.
  final Set<int> counted;
}

/// The exact UTF-8 length of every ballot before it is locked, so the length of the ciphertext does not tell a vote from a retraction or a closing.
const int pollBallotBytes = 192;

const int _maxBits = (1 << pollMaxOptions) - 1;

/// [positions] as bits, position 0 the lowest.
int pollBits(Iterable<int> positions) =>
    positions.fold(0, (bits, i) => bits | (1 << i));

/// The positions of [pollBits].
Set<int> pollPositions(int bits) => {
  for (var i = 0; i < pollMaxOptions; i++)
    if (bits & (1 << i) != 0) i,
};

/// The JSON text that is locked for [ballot]: `{"v":1,"k":"v","i":message,"u":voter,"n":seq,"c":choices,"x":closed,"r":counted,"p":padding}`, choices as bits, padded with spaces to [pollBallotBytes]. It has no `t` and its own `k`, so it is read neither as a message nor as a reaction.
String encodePollBallot(PollBallot ballot) {
  final map = <String, Object?>{
    'v': 1,
    'k': 'v',
    'i': ballot.messageId,
    'u': ballot.userId,
    'n': ballot.seq,
    'c': pollBits(ballot.choices),
    'x': ballot.closed,
    'r': pollBits(ballot.counted),
    'p': '',
  };
  final len = utf8.encode(jsonEncode(map)).length;
  map['p'] = ' ' * (pollBallotBytes - len);
  return jsonEncode(map);
}

/// Reads what [encodePollBallot] made for the ballot of [userId] on [messageId]. Null (never a throw) for anything else, a copy of another ballot replayed into this row included.
PollBallot? decodePollBallot(
  String json, {
  required String messageId,
  required String userId,
}) {
  final Object? map;
  try {
    map = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (map is! Map ||
      map['v'] != 1 ||
      map['k'] != 'v' ||
      map['i'] != messageId ||
      map['u'] != userId) {
    return null;
  }
  final seq = map['n'], choices = map['c'], counted = map['r'];
  final closed = map['x'];
  bool bits(Object? v) => v is int && v >= 0 && v <= _maxBits;
  if (seq is! int || seq < 1 || closed is! bool) return null;
  if (!bits(choices) || !bits(counted) || (!closed && counted != 0)) {
    return null;
  }
  return PollBallot(
    messageId: messageId,
    userId: userId,
    seq: seq,
    choices: pollPositions(choices as int),
    closed: closed,
    counted: pollPositions(counted as int),
  );
}

/// The ballots of one direct chat, by message then member, and who may cast them.
final class LockedPolls {
  const LockedPolls({this.me, this.peer, this.ballots = const {}});

  final String? me;

  /// The chat's other member; null while the chat list is not there yet.
  final String? peer;
  final Map<String, Map<String, PollBallot>> ballots;

  LockedPolls copyWith({
    String? peer,
    Map<String, Map<String, PollBallot>>? ballots,
  }) => LockedPolls(
    me: me,
    peer: peer ?? this.peer,
    ballots: ballots ?? this.ballots,
  );

  /// The option id of position [i] of the locked poll [messageId].
  static String optionId(String messageId, int i) => '$messageId:$i';

  /// The locked poll [message] as it stands, or null when it is none. Only its sender and the chat's other member count, whatever rows the server handed out, and only a choice the poll allows.
  Poll? of(Message message) {
    final draft = message.lockedPoll;
    if (draft == null) return null;
    final sender = message.senderId;
    final other = (sender == me ? peer : me) ?? '';
    final said = ballots[message.id] ?? const <String, PollBallot>{};
    Set<int> fit(Set<int>? choices) =>
        choices == null ||
            choices.any((i) => i >= draft.options.length) ||
            (!draft.multiple && choices.length > 1)
        ? const {}
        : choices;
    final closing = said[sender];
    final closed = closing?.closed ?? false;
    final chosen = {
      sender: fit(closing?.choices),
      other: fit(closed ? closing!.counted : said[other]?.choices),
    };
    return Poll(
      messageId: message.id,
      question: draft.question,
      options: [
        for (final (i, text) in draft.options.indexed)
          PollOption(
            id: optionId(message.id, i),
            text: text,
            votes: chosen.values.where((c) => c.contains(i)).length,
          ),
      ],
      multiple: draft.multiple,
      anonymous: draft.anonymous,
      closed: closed,
      voters: chosen.values.where((c) => c.isNotEmpty).length,
      mine: {for (final i in chosen[me] ?? const {}) optionId(message.id, i)},
      votes: [
        for (final MapEntry(key: user, value: choices) in chosen.entries)
          if (!draft.anonymous || user == me)
            for (final i in choices)
              PollVote(
                messageId: message.id,
                optionId: optionId(message.id, i),
                userId: user,
              ),
      ],
    );
  }
}

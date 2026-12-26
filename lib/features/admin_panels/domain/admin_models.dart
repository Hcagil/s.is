import 'admin_file_rules.dart';
import 'admin_mock_about.dart';

/// Allowed values for [AdminQuestion.topic].
const adminQuestionTopics = <String>[
  'chat',
  'groups',
  'notifications',
  'sign-in',
  'speed',
  'release',
  'admin panels',
  'rules and cards',
  'tools',
  'new design',
  'other',
];

/// How pressing a question is: its group on the Questions page.
enum AdminQuestionGroup { urgent, job, noRush }

/// A question item from the admin export.
final class AdminQuestion {
  /// Creates an [AdminQuestion] with the given values.
  const AdminQuestion({
    required this.id,
    required this.text,
    required this.ctx,
    required this.kind,
    required this.recommended,
    required this.answers,
    required this.waiting,
    this.topic = 'other',
    this.sub = '',
    this.conv,
    this.at = 0,
    this.answer = '',
    this.group = AdminQuestionGroup.job,
  });

  /// Parses values safely using `is` checks. Never throws.
  factory AdminQuestion.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final text = f['question'] is String ? f['question'] as String : '';
    final ctx = f['ctx'] is String ? f['ctx'] as String : '';
    final kind = f['kind'] is String ? f['kind'] as String : 'pick';
    final recommended = f['rec'] is int ? f['rec'] as int? : null;

    final answersRaw = f['answers'];
    final List<String> answers;
    if (answersRaw is List) {
      answers = answersRaw.whereType<String>().toList();
    } else {
      answers = const [];
    }

    final waiting = f['state'] == 'waiting';

    final topicRaw = f['topic'];
    final topic = topicRaw is String && adminQuestionTopics.contains(topicRaw)
        ? topicRaw
        : 'other';
    final subRaw = f['sub'];
    final sub = subRaw is String
        ? (subRaw.length > 200 ? subRaw.substring(0, 200) : subRaw)
        : '';
    final convRaw = f['conv'];
    final conv = convRaw is String && convRaw.isNotEmpty ? convRaw : null;

    return AdminQuestion(
      id: id,
      text: text,
      ctx: ctx,
      kind: kind,
      recommended: recommended,
      answers: answers,
      waiting: waiting,
      topic: topic,
      sub: sub,
      conv: conv,
      at: f['at'] is int ? f['at'] as int : 0,
      answer: f['answer'] is String ? f['answer'] as String : '',
      group: switch (f['group']) {
        'urgent' => AdminQuestionGroup.urgent,
        'norush' => AdminQuestionGroup.noRush,
        _ => AdminQuestionGroup.job,
      },
    );
  }

  /// The answer the computer holds (a waiting question), else empty.
  final String answer;

  /// Group sent by the computer ('urgent' | 'job' | 'norush'); missing or unknown = job waiting, so it is never overlooked.
  final AdminQuestionGroup group;

  /// The question id (Q-letter-number).
  final String id;

  /// The text of the question.
  final String text;

  /// The why line.
  final String ctx;

  /// pick | yesno | text | action
  final String kind;

  /// The recommended answer index, if any.
  final int? recommended;

  /// The list of possible answers.
  final List<String> answers;

  /// Answered and sent, not yet read by the computer.
  final bool waiting;

  /// One of [adminQuestionTopics].
  final String topic;

  /// Subtopic, empty when none.
  final String sub;

  /// Conversation label like c-NN, null when none.
  final String? conv;

  /// Seconds since the epoch when the question was asked; 0 = unknown.
  final int at;
}

/// A decided (answered or closed) question, read only.
final class AdminDecided {
  final String id;
  final String text;
  final String answer;
  final bool closed;
  final String? conv;

  /// Seconds since the epoch; 0 = unknown.
  final int at;

  const AdminDecided({
    required this.id,
    required this.text,
    required this.answer,
    required this.closed,
    required this.conv,
    this.at = 0,
  });

  factory AdminDecided.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final text = f['question'] is String ? f['question'] as String : '';
    final answer = f['answer'] is String ? f['answer'] as String : '';
    final closed = f['state'] == 'closed';
    final convRaw = f['conv'];
    final conv = convRaw is String && convRaw.isNotEmpty ? convRaw : null;
    return AdminDecided(
      id: id,
      text: text,
      answer: answer,
      closed: closed,
      conv: conv,
      at: f['at'] is int ? f['at'] as int : 0,
    );
  }
}

/// A task item from the admin export.
final class AdminTask {
  /// Creates an [AdminTask] with the given values.
  const AdminTask({
    required this.id,
    required this.name,
    required this.change,
    required this.basis,
    required this.group,
  });

  /// Parses values safely using `is` checks. Never throws.
  factory AdminTask.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final name = f['name'] is String ? f['name'] as String : '';
    final change = f['change'] is String ? f['change'] as String : '';

    final basisRaw = f['basis'];
    final List<String> basis;
    if (basisRaw is List) {
      basis = basisRaw.map((e) => e.toString()).toList();
    } else if (basisRaw is String && basisRaw.isNotEmpty) {
      basis = [basisRaw];
    } else {
      basis = const [];
    }

    final match = RegExp(r'^T-([MCS])-').firstMatch(id);
    final group = match != null ? match.group(1)! : 'M';

    return AdminTask(
      id: id,
      name: name,
      change: change,
      basis: basis,
      group: group,
    );
  }

  /// The task id (T-letter-number).
  final String id;

  /// The name of the task.
  final String name;

  /// One plain sentence of the change.
  final String change;

  /// The decision ids the task is based on.
  final List<String> basis;

  /// The group letter (M, C or S) taken from the id.
  final String group;
}

/// A conversation item from the admin export.
final class AdminConversation {
  /// Creates an [AdminConversation] with the given values.
  const AdminConversation({
    required this.id,
    required this.topic,
    required this.at,
    required this.unread,
    required this.waiting,
    this.seen = 0,
    this.mat = 0,
    this.pinnedAt = 0,
    this.doneAt = 0,
    this.n = 0,
    this.histAt = 0,
    this.histN = 0,
    this.full,
  });

  /// Parses values safely using `is` checks. Never throws.
  factory AdminConversation.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final topic = f['topic'] is String ? f['topic'] as String : '';
    final at = f['at'] is int ? f['at'] as int : 0;
    final unread = f['unread'] == true;
    final waiting = f['waiting'] is int ? f['waiting'] as int : 0;

    return AdminConversation(
      id: id,
      topic: topic,
      at: at,
      unread: unread,
      waiting: waiting,
      seen: f['seen'] is int ? f['seen'] as int : 0,
      mat: f['mat'] is int ? f['mat'] as int : 0,
      pinnedAt: f['pinned_at'] is int ? f['pinned_at'] as int : 0,
      doneAt: f['done_at'] is int ? f['done_at'] as int : 0,
      n: f['n'] is int ? f['n'] as int : 0,
      histAt: f['hist_at'] is int ? f['hist_at'] as int : 0,
      histN: f['hist_n'] is int ? f['hist_n'] as int : 0,
      full: f['full'] is bool ? f['full'] as bool : null,
    );
  }

  /// The conversation id.
  final String id;

  /// The topic of the conversation.
  final String topic;

  /// Seconds since the epoch of the newest activity.
  final int at;

  /// Whether the conversation has unread messages.
  final bool unread;

  /// How many owner messages nobody has answered yet.
  final int waiting;

  /// Seconds since the epoch up to which the owner has read (computer value); 0 = unknown.
  final int seen;

  /// Seconds since the epoch of the newest manager message; 0 = none or unknown.
  final int mat;

  /// Seconds since the epoch when the conversation was pinned (computer value); 0 = not pinned.
  final int pinnedAt;

  /// Seconds since the epoch when the owner closed the conversation with Done (computer value); 0 = not done.
  final int doneAt;

  /// How many messages the computer says the conversation has (0 = unknown).
  final int n;

  /// When the computer got the history request (computer seconds); 0 = never asked or expired.
  final int histAt;

  /// How many of this conversation's messages the computer sent for the history request.
  final int histN;

  /// true = the whole conversation was sent, false = only the newest [histN]; null = no history answer.
  final bool? full;

  /// Whether the conversation is pinned.
  bool get isPinned => pinnedAt > 0;

  /// Whether the conversation is in the Done list.
  bool get isDone => doneAt > 0;

  /// Whether the conversation is unread, given what this phone read ([readUpto]). An old computer sends neither [seen] nor [mat]: then the old [unread] bool decides.
  bool isUnread(int readUpto) => seen == 0 && mat == 0
      ? unread
      : mat > (seen > readUpto ? seen : readUpto);
}

/// A card item from the admin export.
final class AdminCard {
  /// Creates an [AdminCard] with the given values.
  const AdminCard({
    required this.id,
    required this.type,
    required this.state,
    required this.applies,
    required this.area,
    required this.when,
    required this.oneLiner,
    required this.words,
    required this.allows,
    required this.forbids,
  });

  /// Parses values safely using `is` checks. Never throws.
  factory AdminCard.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final type = f['type'] == 'app' ? 'app' : 'rule';
    final state = f['state'] == 'proposed' ? 'proposed' : 'active';
    final applies =
        f['applies'] is String && (f['applies'] as String).isNotEmpty
        ? f['applies'] as String
        : null;
    final area = f['area'] is String && (f['area'] as String).isNotEmpty
        ? f['area'] as String
        : null;

    final whenRaw = f['when'];
    final List<String> when;
    if (whenRaw is List) {
      when = whenRaw.whereType<String>().toList();
    } else {
      when = const [];
    }

    final oneLiner = f['one_liner'] is String ? f['one_liner'] as String : '';

    final wordsRaw = f['words'];
    final List<String> words;
    if (wordsRaw is List) {
      words = wordsRaw.whereType<String>().toList();
    } else {
      words = const [];
    }

    final allows = f['allows'] is String && (f['allows'] as String).isNotEmpty
        ? f['allows'] as String
        : null;
    final forbids =
        f['forbids'] is String && (f['forbids'] as String).isNotEmpty
        ? f['forbids'] as String
        : null;

    return AdminCard(
      id: id,
      type: type,
      state: state,
      applies: applies,
      area: area,
      when: when,
      oneLiner: oneLiner,
      words: words,
      allows: allows,
      forbids: forbids,
    );
  }

  /// The card id.
  final String id;

  /// 'app' or 'rule'.
  final String type;

  /// 'proposed' or 'active'.
  final String state;

  /// Role letters of a rule card as one string (for example 'M, L'), else null.
  final String? applies;

  /// The area of an app card, else null.
  final String? area;

  /// When the card is read (for example 'always').
  final List<String> when;

  /// The first words of the card.
  final String oneLiner;

  /// The owner's words, one entry per line.
  final List<String> words;

  /// What the card allows, if any.
  final String? allows;

  /// What the card forbids, if any.
  final String? forbids;
}

/// A message item from the admin export.
final class AdminMessage {
  /// Creates an [AdminMessage] with the given values.
  const AdminMessage({
    required this.id,
    required this.at,
    required this.from,
    required this.text,
    required this.conv,
    this.sent,
    this.seq,
    this.fileId,
    this.caption,
    this.about,
    this.aid,
  });

  /// Parses values safely using `is` checks. Never throws.
  factory AdminMessage.fromFields(Map<String, Object?> f) {
    final id = f['id'] is String ? f['id'] as String : '';
    final at = f['at'] is int ? f['at'] as int : 0;
    final from = f['from'] is String ? f['from'] as String : 'owner';
    final text = f['text'] is String ? f['text'] as String : '';
    final conv = f['conv'] is String ? f['conv'] as String? : null;

    final sent = f['sent'] is int && (f['sent'] as int) > 0
        ? f['sent'] as int
        : null;
    final seq = f['seq'] is int ? f['seq'] as int : null;
    final fid = f['file_id'];
    final fileId = fid is String && RegExp(r'^[0-9a-f]{1,32}$').hasMatch(fid)
        ? fid
        : null;

    final cap = f['caption'];

    return AdminMessage(
      id: id,
      at: at,
      from: from,
      text: text,
      conv: conv,
      sent: sent,
      seq: seq,
      fileId: fileId,
      caption: cap is String && cap.isNotEmpty && cap.length <= adminCaptionMax
          ? cap
          : null,
      about: AdminMockAbout.tryParse(f['about']),
      aid: f['aid'] is String ? f['aid'] as String : null,
    );
  }

  /// The phone's own id of the send this row came from; null from an older computer.
  final String? aid;

  /// The mock this message is about, or null.
  final AdminMockAbout? about;

  /// The message id.
  final String id;

  /// Seconds since the epoch.
  final int at;

  /// owner | manager
  final String from;

  /// The text content of the message.
  final String text;

  /// The conversation this message belongs to, if any.
  final String? conv;

  /// Unix seconds the message was really sent (the computer adds it; null on old messages).
  final int? sent;

  /// Running number the computer gave the message, unique; null on old messages.
  final int? seq;

  /// The phone's own id of the file this line is about (lowercase hex), when the computer says so; null otherwise.
  final String? fileId;

  /// The caption of the phone-sent file this line is about (the computer echoes it here, not in a pointer); null when none.
  final String? caption;

  /// The time to show and order by.
  int get shownAt => sent ?? at;

  /// Order inside the same second.
  int get tie => seq ?? _idNumber(id);

  static int _idNumber(String id) {
    final matches = RegExp(r'\d+').allMatches(id);
    if (matches.isEmpty) return 0;
    final last = matches.last;
    return int.tryParse(id.substring(last.start, last.end)) ?? 0;
  }
}

/// Oldest first: by sent time, then running number; old messages by at, then the number in their id.
int compareAdminMessages(AdminMessage a, AdminMessage b) {
  final cmp = a.shownAt.compareTo(b.shownAt);
  if (cmp != 0) return cmp;
  final tieCmp = a.tie.compareTo(b.tie);
  if (tieCmp != 0) return tieCmp;
  return a.id.compareTo(b.id);
}

import 'admin_file_entry.dart';
import 'admin_file_rules.dart';
import 'admin_models.dart';

/// A single row in the admin talk feed.
final class TalkFeedItem {
  const TalkFeedItem({
    required this.at,
    this.message,
    this.file,
    this.captionFrom,
    this.captionAbove = false,
  });

  /// Local time shown on the row.
  final DateTime at;

  /// Null when the row is only a file. Set together with [file] for a mock: one row.
  final AdminMessage? message;

  /// Null when the row is only text.
  final AdminFileEntry? file;

  /// The line that names a phone-sent file (it carries the caption); null otherwise.
  final AdminMessage? captionFrom;

  /// The message right above already says the file's caption: the card leaves it out.
  final bool captionAbove;
}

/// A file whose card replaces its own text line.
bool talkFileReplacesLine(AdminFileEntry f) =>
    !f.isMock &&
    switch (f.state) {
      AdminFileState.sending ||
      AdminFileState.sent ||
      AdminFileState.receiving ||
      AdminFileState.ready => true,
      _ => false,
    };

DateTime talkTimeOfMessage(AdminMessage m) =>
    DateTime.fromMillisecondsSinceEpoch(m.shownAt * 1000);

/// The time of the last message of each conversation.
Map<String, DateTime> lastTimeByConv(List<AdminMessage> messages) {
  final Map<String, AdminMessage> last = {};
  for (final m in messages) {
    final conv = m.conv;
    if (conv == null) continue;
    final existing = last[conv];
    if (existing == null || compareAdminMessages(existing, m) < 0) {
      last[conv] = m;
    }
  }
  return {for (final e in last.entries) e.key: talkTimeOfMessage(e.value)};
}

/// The rows of one conversation, oldest first. A down file that has a message with its own id, or an up file whose message names it (file_id), is ONE row (the file's card carries the message's time); a card replaces the text line, any other state keeps the line and puts the file row right after it. A mock and its message are one row; any other file of a computer message stands right after it, at its time.
List<TalkFeedItem> buildTalkFeed(
  List<AdminMessage> messages,
  List<AdminFileEntry> files,
) {
  final byId = {for (final m in messages) m.id: m};
  // A phone-sent file's line names the file by the id after the 'u' of its entry id.
  final byFileId = {
    for (final m in messages)
      if (m.fileId != null && m.from == 'owner') m.fileId!: m,
  };
  // A file the computer sends inside a message carries that message's item id.
  final byItemId = {for (final m in messages) 'm:${m.id}': m};
  final rows = <({int secs, int tie, int sub, TalkFeedItem item})>[];
  final replaced = <String>{};

  for (final f in files) {
    final m = f.id.startsWith('u')
        ? byFileId[f.id.substring(1)]
        : f.dir == AdminFileDir.down
        ? byId[f.id] ?? byItemId[f.id]
        : null;
    if (m != null) {
      if (f.isMock) {
        replaced.add(m.id);
        rows.add((
          secs: m.shownAt,
          tie: m.tie,
          sub: 0,
          item: TalkFeedItem(at: talkTimeOfMessage(m), message: m, file: f),
        ));
        continue;
      }
      // The computer's words stay: its file stands right after them.
      final replaces =
          talkFileReplacesLine(f) && (m.from == 'owner' || f.id == m.id);
      if (replaces) replaced.add(m.id);
      final caption = (f.pointer?.meta ?? f.meta)?.caption?.trim();
      rows.add((
        secs: m.shownAt,
        tie: m.tie,
        sub: replaces ? 0 : 1,
        item: TalkFeedItem(
          at: talkTimeOfMessage(m),
          file: f,
          // Also an own photo that came back: the pointer's caption still wins.
          captionFrom: m.from == 'owner' ? m : null,
          captionAbove:
              !replaces &&
              f.dir == AdminFileDir.down &&
              caption == m.text.trim(),
        ),
      ));
    } else {
      rows.add((
        secs: f.at ~/ 1000,
        tie: f.at,
        sub: 1,
        item: TalkFeedItem(
          at: DateTime.fromMillisecondsSinceEpoch(f.at),
          file: f,
        ),
      ));
    }
  }

  for (final m in messages) {
    if (!replaced.contains(m.id)) {
      rows.add((
        secs: m.shownAt,
        tie: m.tie,
        sub: 0,
        item: TalkFeedItem(at: talkTimeOfMessage(m), message: m),
      ));
    }
  }

  // List.sort is not stable: the row index is the last tie-break.
  final order = List<int>.generate(rows.length, (i) => i)
    ..sort((a, b) {
      final x = rows[a], y = rows[b];
      final c = x.secs != y.secs
          ? x.secs.compareTo(y.secs)
          : x.tie != y.tie
          ? x.tie.compareTo(y.tie)
          : x.sub.compareTo(y.sub);
      return c != 0 ? c : a.compareTo(b);
    });

  return [for (final i in order) rows[i].item];
}

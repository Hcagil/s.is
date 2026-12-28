import 'admin_dashboard.dart';
import 'admin_item.dart';
import 'admin_models.dart';
import 'admin_pc.dart';

/// What the four panels show, built from the computer's items.
final class AdminSnapshot {
  const AdminSnapshot._(this._items, this.cursor, this.truncated);
  static const AdminSnapshot empty = AdminSnapshot._({}, 0, false);
  final Map<String, AdminItem> _items;

  /// The computer's cursor of the newest change in this snapshot.
  final int cursor;

  /// True when the computer left older messages out.
  final bool truncated;

  /// A complete snapshot: REPLACES everything (items with removed == true are ignored).
  factory AdminSnapshot.full(
    List<AdminItem> items, {
    required int cursor,
    required bool truncated,
  }) {
    final map = <String, AdminItem>{};
    for (final item in items) {
      if (item.removed) continue;
      map[item.id] = _noKey(item);
    }
    return AdminSnapshot._(map, cursor, truncated);
  }

  /// A file pointer's key stays in secure storage only: it never enters the kept or saved snapshot.
  static AdminItem _noKey(AdminItem i) => i.kind != 'file'
      ? i
      : AdminItem(
          id: i.id,
          kind: i.kind,
          seq: i.seq,
          removed: i.removed,
          fields: {...i.fields}..remove('key'),
        );

  /// Applies a delta to this snapshot.
  AdminSnapshot withDelta(List<AdminItem> items, int newCursor) {
    final map = Map<String, AdminItem>.of(_items);
    for (final item in items) {
      if (item.removed) {
        map.remove(item.id);
      } else {
        map[item.id] = _noKey(item);
      }
    }
    return AdminSnapshot._(map, newCursor, truncated);
  }

  /// Questions in this snapshot.
  List<AdminQuestion> get questions => _items.values
      .where((item) => item.kind == 'question')
      .map((item) => AdminQuestion.fromFields(item.fields))
      .toList();

  /// Decided questions; a number still in the open list is left out (it wins).
  List<AdminDecided> get decided {
    final open = {for (final q in questions) q.id};
    return _items.values
        .where((item) => item.kind == 'decided')
        .map((item) => AdminDecided.fromFields(item.fields))
        .where((d) => d.id.isNotEmpty && !open.contains(d.id))
        .toList();
  }

  /// Tasks in this snapshot.
  List<AdminTask> get tasks => _items.values
      .where((item) => item.kind == 'task')
      .map((item) => AdminTask.fromFields(item.fields))
      .toList();

  /// Cards in this snapshot, by id.
  List<AdminCard> get cards =>
      _items.values
          .where((item) => item.kind == 'card')
          .map((item) => AdminCard.fromFields(item.fields))
          .where((c) => c.id.isNotEmpty)
          .toList()
        ..sort((a, b) => a.id.compareTo(b.id));

  /// Conversations in this snapshot, newest first.
  List<AdminConversation> get conversations {
    final list = _items.values
        .where((item) => item.kind == 'talk' && item.fields['conv'] == true)
        .map((item) => AdminConversation.fromFields(item.fields))
        .toList();
    list.sort((a, b) => b.at.compareTo(a.at));
    return list;
  }

  /// Messages in this snapshot, oldest first.
  List<AdminMessage> get messages {
    final list = _items.values
        .where((item) => item.kind == 'talk' && item.fields['conv'] != true)
        .map((item) => AdminMessage.fromFields(item.fields))
        .toList();
    list.sort(compareAdminMessages);
    return list;
  }

  /// Returns this snapshot plus the Talk messages of [old] that this one no longer carries (a resync holds only the last 200 messages per conversation). Only messages of conversations that still exist here are kept.
  AdminSnapshot keepOlderMessages(AdminSnapshot old) {
    final convIds = {for (final c in conversations) c.id};
    final map = Map<String, AdminItem>.of(_items);
    for (final item in old._items.values) {
      if (item.kind != 'talk' || item.fields['conv'] is! String) continue;
      if (!convIds.contains(item.fields['conv'])) continue;
      map.putIfAbsent(item.id, () => item);
    }
    return AdminSnapshot._(map, cursor, truncated);
  }

  /// The dashboard item, if present.
  AdminDashboard? get dashboard {
    final item = _items['dashboard'];
    if (item == null) return null;
    return AdminDashboard.fromFields(item.fields);
  }

  /// The whole task list, in the parts the computer sends; empty from an old one.
  List<Map<String, Object?>> get taskList => [
    for (final item in _items.values)
      if (item.kind == 'tasklist') item.fields,
  ];

  /// The task list of the Tasks page, its groups and numbers.
  AdminTaskBoard get taskBoard =>
      adminTaskBoard(dashboard?.sessions ?? const [], taskList);

  /// The computer's own numbers, or null when it never sent them.
  AdminPc? get pc {
    final item = _items['pc'];
    return item == null ? null : AdminPc.fromFields(item.fields);
  }

  Map<String, Object?> toJson() => {
    'cursor': cursor,
    'truncated': truncated,
    'items': [for (final i in _items.values) i.toJson()],
  };

  static AdminSnapshot? tryFromJson(Object? raw) {
    try {
      if (raw is! Map) return null;
      final itemsRaw = raw['items'];
      if (itemsRaw is! List) return null;
      final cursor = raw['cursor'];
      if (cursor is! int) return null;
      final items = <AdminItem>[];
      for (final entry in itemsRaw) {
        if (entry is Map) {
          items.add(AdminItem.fromJson(Map<String, Object?>.from(entry)));
        }
      }
      final truncated = raw['truncated'] == true;
      return AdminSnapshot.full(items, cursor: cursor, truncated: truncated);
    } catch (_) {
      return null;
    }
  }
}

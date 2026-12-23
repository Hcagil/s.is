import 'dart:convert';

import 'admin_answer.dart';
import 'admin_models.dart';

/// One entry of the computer's export (plaintext, after decryption).
final class AdminItem {
  const AdminItem({
    required this.id,
    required this.kind,
    required this.seq,
    required this.removed,
    required this.fields,
  });

  /// `q:<Q-id>`, `t:<T-id>`, `m:<msg id>`, `c:<conv id>` or `dashboard`.
  final String id;

  /// talk | question | task | dashboard
  final String kind;

  final int seq;

  /// True for an item that left the lists; its [fields] are empty.
  final bool removed;

  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'seq': seq,
    'removed': removed,
    'fields': fields,
  };

  factory AdminItem.fromJson(Map<String, Object?> j) {
    final id = j['id'] is String ? j['id'] as String : '';
    final kind = j['kind'] is String ? j['kind'] as String : '';
    final seq = j['seq'] is int ? j['seq'] as int : 0;
    final removed = j['removed'] == true;
    final fields = j['fields'] is Map
        ? Map<String, Object?>.from(j['fields'] as Map)
        : const <String, Object?>{};
    return AdminItem(
      id: id,
      kind: kind,
      seq: seq,
      removed: removed,
      fields: fields,
    );
  }
}

/// A decrypted message from the computer.
sealed class AdminDown {
  const AdminDown();
}

/// One part of a full snapshot: {"t":"snapshot","id":"e1s5","part":1,"parts":3,"cursor":N,"truncated":false,"items":[...]}.
final class AdminSnapshotPart extends AdminDown {
  const AdminSnapshotPart({
    required this.id,
    required this.part,
    required this.parts,
    required this.cursor,
    required this.truncated,
    required this.items,
    this.results = const [],
    this.files = const [],
  });
  final String id;
  final int part;
  final int parts;
  final int cursor;
  final bool truncated;
  final List<AdminItem> items;

  /// Answer results (part 1 only).
  final List<AdminAnswerResult> results;

  /// Items of kind 'file', kept apart from [items] on purpose (they hold a key).
  final List<AdminItem> files;
}

/// A change since the last cursor: {"t":"items","cursor":N,"items":[...]}.
final class AdminDelta extends AdminDown {
  const AdminDelta({
    required this.cursor,
    required this.items,
    this.results = const [],
    this.files = const [],
  });
  final int cursor;
  final List<AdminItem> items;
  final List<AdminAnswerResult> results;

  /// Items of kind 'file', kept apart from [items] on purpose (they hold a key).
  final List<AdminItem> files;
}

/// Reads one decrypted message. Never throws: bad JSON, an unknown "t", or a wrong shape gives null.
AdminDown? parseDown(String json) {
  try {
    final root = jsonDecode(json);
    if (root is! Map) return null;
    final t = root['t'];
    if (t is! String) return null;

    if (t == 'snapshot') {
      final id = root['id'];
      if (id is! String || id.isEmpty) return null;
      final part = root['part'];
      final parts = root['parts'];
      if (part is! int || parts is! int) return null;
      if (part < 1 || parts < 1 || part > parts || parts > 1000) return null;
      final cursor = root['cursor'];
      final (parsedItems, parsedFiles) = _splitFiles(
        _parseItems(root['items']),
      );
      return AdminSnapshotPart(
        id: id,
        part: part,
        parts: parts,
        cursor: cursor is int ? cursor : 0,
        truncated: root['truncated'] == true,
        items: parsedItems,
        files: parsedFiles,
        results: parseAnswerResults(root['results']),
      );
    }

    if (t == 'items') {
      final cursor = root['cursor'];
      final (parsedItems, parsedFiles) = _splitFiles(
        _parseItems(root['items']),
      );
      return AdminDelta(
        cursor: cursor is int ? cursor : 0,
        items: parsedItems,
        files: parsedFiles,
        results: parseAnswerResults(root['results']),
      );
    }

    return null;
  } on FormatException {
    return null;
  }
}

List<AdminItem> _parseItems(Object? raw) {
  if (raw is! List) return const [];

  final result = <AdminItem>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final id = entry['id'];
    if (id is! String || id.isEmpty) continue;
    final kind = entry['kind'];
    if (kind is! String) continue;
    final seq = entry['seq'];
    final fieldsRaw = entry['fields'];
    result.add(
      AdminItem(
        id: id,
        kind: kind,
        seq: seq is int ? seq : 0,
        removed: entry['removed'] == true,
        fields: fieldsRaw is Map
            ? Map<String, Object?>.from(fieldsRaw)
            : const {},
      ),
    );
  }
  return result;
}

/// (items, files) of [parsed], with every file pointer taken out. A pointer holds the file key, so it must never reach the stored snapshot: an item of kind 'file' goes to files whole; a talk item with a Map in fields['file'] stays in items WITHOUT that field, and its pointer goes to files as an item of kind 'file' with the talk item's id (the talk item's `conv` is added to the pointer map when the pointer has no `conv`).
(List<AdminItem>, List<AdminItem>) _splitFiles(List<AdminItem> parsed) {
  final items = <AdminItem>[];
  final files = <AdminItem>[];
  for (final item in parsed) {
    final pointer = item.fields['file'];
    if (item.kind == 'file') {
      files.add(item);
    } else if (item.kind == 'talk' && pointer is Map) {
      final rest = Map<String, Object?>.from(item.fields)..remove('file');
      items.add(
        AdminItem(
          id: item.id,
          kind: item.kind,
          seq: item.seq,
          removed: item.removed,
          fields: rest,
        ),
      );
      final p = Map<String, Object?>.from(pointer);
      if (p['conv'] is! String && rest['conv'] is String) {
        p['conv'] = rest['conv'];
      }
      // An own file has one entry, found by its file id.
      final line = AdminMessage.fromFields(rest);
      final own = line.from == 'owner' && line.fileId != null;
      files.add(
        AdminItem(
          id: own ? 'u${line.fileId}' : item.id,
          kind: 'file',
          seq: item.seq,
          removed: item.removed,
          fields: p,
        ),
      );
    } else {
      items.add(item);
    }
  }
  return (items, files);
}

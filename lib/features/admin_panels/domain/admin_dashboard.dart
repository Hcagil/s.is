import 'dart:math' as math;

import 'admin_file_rules.dart';

/// One open task row. name/about/waits/waitsFor are new and empty from an old computer.
typedef AdminTaskRow = ({
  String state,
  String goal,
  String name,
  String about,
  String waits,
  String waitsFor,
});

/// Session data for one desk session.
final class AdminSession {
  const AdminSession({
    required this.name,
    required this.contextK,
    required this.counts,
    required this.rows,
    required this.todo,
    this.groups = const {},
  });

  /// Builds an [AdminSession] from the exported fields; never throws.
  factory AdminSession.fromFields(Map<String, Object?> f) {
    final name = f['name']?.toString() ?? '';
    final contextK = f['ctx'] is num ? f['ctx'] as num : null;

    final countsRaw = f['counts'];
    final Map<String, int> counts;
    if (countsRaw is Map) {
      final rawMap = Map<String, Object?>.from(countsRaw);
      counts = {
        for (final entry in rawMap.entries)
          if (entry.value is int) entry.key.toString(): entry.value as int,
      };
    } else {
      counts = const {};
    }

    final rowsRaw = f['rows'];
    final List<AdminTaskRow> rows;
    if (rowsRaw is List) {
      rows = <AdminTaskRow>[
        for (final element in rowsRaw)
          if (element is Map) _parseRow(Map<String, Object?>.from(element)),
      ];
    } else {
      rows = const [];
    }

    final todoRaw = f['todo'];
    final List<String> todo;
    if (todoRaw is List) {
      todo = <String>[
        for (final element in todoRaw)
          if (element is Map)
            _parseTodoItem(Map<String, Object?>.from(element)),
      ];
    } else {
      todo = const [];
    }

    final groups = <AdminTaskGroup, int>{};
    final groupsRaw = f['groups'];
    if (groupsRaw is List) {
      for (final element in groupsRaw) {
        if (element is! Map) continue;
        final group = switch (element['key']) {
          'you' => AdminTaskGroup.waitsYou,
          'testers' => AdminTaskGroup.testers,
          'designer' => AdminTaskGroup.designer,
          'progress' => AdminTaskGroup.working,
          'release' => AdminTaskGroup.release,
          'notstarted' => AdminTaskGroup.notStarted,
          'later' => AdminTaskGroup.later,
          _ => null,
        };
        final n = element['n'];
        if (group == null || n is! int || n <= 0) continue;
        groups[group] = (groups[group] ?? 0) + n;
      }
    }

    return AdminSession(
      name: name,
      contextK: contextK,
      counts: counts,
      rows: rows,
      todo: todo,
      groups: groups,
    );
  }

  /// The session name.
  final String name;

  /// The context size in thousands, or null.
  final num? contextK;

  /// Task counts by state.
  final Map<String, int> counts;

  /// Open rows with state and goal.
  final List<AdminTaskRow> rows;

  /// Open to-do lines.
  final List<String> todo;

  /// Tasks per group as the computer counted them; empty from an old computer.
  final Map<AdminTaskGroup, int> groups;

  static AdminTaskRow _parseRow(Map<String, Object?> m) {
    String text(String key) => m[key] is String ? m[key] as String : '';
    return (
      state: m['state']?.toString() ?? '',
      goal: m['goal']?.toString() ?? '',
      name: text('name'),
      about: text('about'),
      waits: text('waits'),
      waitsFor: text('waits_for'),
    );
  }

  static String _parseTodoItem(Map<String, Object?> m) {
    final listVal = m['list'];
    final String listStr = listVal != null ? listVal.toString() : '';

    final openVal = m['open'];
    final String openStr;
    if (openVal is List) {
      openStr = openVal.map((e) => e.toString()).join(', ');
    } else {
      openStr = '';
    }

    return '$listStr: $openStr';
  }
}

/// One row of "running now": a session, agent or worker, with its caller.
final class AdminWorkEntry {
  const AdminWorkEntry({
    required this.title,
    this.who = '',
    this.id,
    this.parent,
    this.state = '',
    this.depth = 0,
  });

  /// Builds an entry from one exported element; never throws.
  factory AdminWorkEntry.fromElement(Object? element) {
    if (element is! Map) return AdminWorkEntry(title: element.toString());
    final who = (element['who'] ?? element['name'])?.toString() ?? '';
    final goal = (element['doing'] ?? element['goal'])?.toString() ?? '';
    final rawState = element['state']?.toString() ?? '';
    final state = const {'running', 'shell', 'stale'}.contains(rawState)
        ? rawState
        : (element['stale'] == true ? 'stale' : '');
    final id = element['id']?.toString();
    final parent = element['parent']?.toString();
    return AdminWorkEntry(
      title: [if (who.isNotEmpty) who, if (goal.isNotEmpty) goal].join(': '),
      who: who,
      id: (id == null || id.isEmpty) ? null : id,
      parent: (parent == null || parent.isEmpty) ? null : parent,
      state: state,
      depth: element['depth'] is num ? (element['depth'] as num).toInt() : 0,
    );
  }

  /// The text shown: "who: doing".
  final String title;

  /// The name of this session or agent (empty when unknown).
  final String who;

  /// Its id, or null (old computer).
  final String? id;

  /// The id of the caller, or null (top level, or old computer).
  final String? parent;

  /// 'running', 'shell', 'stale', or '' when unknown.
  final String state;

  /// 0 for a top-level session, 1 for what it called, and so on.
  final int depth;
}

/// One rate limit of the Claude plan (for example the 5 hour or weekly limit).
final class AdminRateLimit {
  /// Creates an [AdminRateLimit].
  const AdminRateLimit({
    required this.kind,
    required this.percentUsed,
    this.resetsAt,
  });

  /// Builds one from an exported map; null when it has no usable kind or percent.
  static AdminRateLimit? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final pct = raw['percentUsed'];
    if (kind is! String || kind.isEmpty || pct is! num || !pct.isFinite) {
      return null;
    }
    final at = raw['resetsAt'];
    return AdminRateLimit(
      kind: kind,
      percentUsed: pct.toInt(),
      resetsAt: at is String ? at : null,
    );
  }

  /// Which limit it is (for example the 5 hour or the weekly one).
  final String kind;

  /// How much of the limit is used, in percent.
  final int percentUsed;

  /// When the limit resets (text from the computer), or null.
  final String? resetsAt;
}

/// Dashboard data: what works now and the sessions.
final class AdminDashboard {
  /// True when the computer status is missing or older than 5 minutes.
  final bool stale;

  /// Focus mode: 'normal', 'focus' or 'ultra'; null when the computer did not send it.
  final String? focusMode;

  /// The computer's own uid from the sealed snapshot (the only trusted source for file paths); null for an old computer.
  final String? bridgeUid;

  /// Eco mode: true = on, false = off, null when the computer did not send it.
  final bool? ecoOn;

  const AdminDashboard({
    required this.working,
    required this.sessions,
    this.usage = const [],
    this.stale = false,
    this.at,
    this.focusMode,
    this.ecoOn,
    this.bridgeUid,
    this.mockApproved = const {},
    this.mockShipping = const {},
    this.mockTakenBack = const {},
    this.mockTopics = const {},
    this.mockChanging = const {},
    this.mockTakenBackIds = const {},
  });

  /// Builds an [AdminDashboard] from the exported fields; never throws.
  factory AdminDashboard.fromFields(Map<String, Object?> f) {
    final workingRaw = f['working'];
    final List<AdminWorkEntry> working;
    if (workingRaw is List) {
      working = <AdminWorkEntry>[
        for (final element in workingRaw) AdminWorkEntry.fromElement(element),
      ];
    } else {
      working = const [];
    }

    final sessionsRaw = f['sessions'];
    final List<AdminSession> sessions;
    if (sessionsRaw is List) {
      sessions = <AdminSession>[
        for (final element in sessionsRaw)
          if (element is Map)
            AdminSession.fromFields(Map<String, Object?>.from(element)),
      ];
    } else {
      sessions = const [];
    }

    final usageRaw = f['usage'];
    final limitsRaw = usageRaw is Map ? usageRaw['rateLimits'] : null;
    final usage = <AdminRateLimit>[
      if (limitsRaw is List)
        for (final e in limitsRaw) ?AdminRateLimit.tryParse(e),
    ];

    final focusRaw = f['focus'];
    final focusWord = focusRaw is Map ? focusRaw['mode'] : null;
    final ecoRaw = f['eco'];
    final approvedRaw = f['mock_approved'];
    final mockApproved = <int, int>{
      if (approvedRaw is List)
        for (final e in approvedRaw)
          if (e is Map && e['n'] is int && e['v'] is int)
            e['n'] as int: e['v'] as int,
    };
    // {"number": version}; anything else is skipped.
    Map<int, int> versions(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (int.tryParse('${e.key}') case final n? when e.value is int)
            n: e.value as int,
    };
    final mockShipping = versions(f['mock_shipping']);
    final mockTakenBack = versions(f['mock_taken_back']);
    final topicsRaw = f['mock_topics'];
    final mockTopics = <int, String>{
      if (topicsRaw is Map)
        for (final e in topicsRaw.entries)
          if (int.tryParse('${e.key}') case final n? when e.value is String)
            n: e.value as String,
    };
    final idsRaw = f['mock_taken_back_ids'];
    final mockTakenBackIds = <String>{
      if (idsRaw is List)
        for (final e in idsRaw)
          if (e is String) e,
    };
    final ecoWord = ecoRaw is Map ? ecoRaw['mode'] : null;

    return AdminDashboard(
      working: working,
      sessions: sessions,
      usage: usage,
      stale: f['stale'] == true,
      at: f['at'] is num ? (f['at'] as num).toInt() : null,
      focusMode:
          focusWord is String &&
              const {'normal', 'focus', 'ultra'}.contains(focusWord)
          ? focusWord
          : null,
      ecoOn: ecoWord == 'on' ? true : (ecoWord == 'off' ? false : null),
      bridgeUid:
          f['bridge_uid'] is String &&
              adminFileUuidOk(f['bridge_uid'] as String)
          ? f['bridge_uid'] as String
          : null,
      mockApproved: mockApproved,
      mockShipping: mockShipping,
      mockTakenBack: mockTakenBack,
      mockTopics: mockTopics,
      mockChanging: versions(f['mock_changing']),
      mockTakenBackIds: mockTakenBackIds,
    );
  }

  /// When the computer made this status, in seconds since epoch, or null.
  final int? at;

  /// What works now (sessions and workers).
  final List<AdminWorkEntry> working;

  /// The desk sessions.
  final List<AdminSession> sessions;

  /// The rate limits the computer sent (empty when none).
  final List<AdminRateLimit> usage;

  /// Mocks the computer marked approved: mock number -> newest approved version.
  final Map<int, int> mockApproved;

  /// Mocks being shipped: mock number -> newest version on its way.
  final Map<int, int> mockShipping;

  /// Mocks whose approval the computer took back: mock number -> newest version.
  final Map<int, int> mockTakenBack;

  /// Mock number -> the topic of its card on the Mocks page.
  final Map<int, String> mockTopics;

  /// Mocks being changed: mock number -> the version being changed.
  final Map<int, int> mockChanging;

  /// Ids of approvals that no longer count.
  final Set<String> mockTakenBackIds;

  /// True when this status is too old to show; [nowSec] is seconds since
  /// epoch, 300 s is the computer's own limit.
  bool isStale(int nowSec) => stale || (at != null && nowSec - at! > 300);
}

/// Not started tasks the computer counted but did not send.
int adminHiddenTasks(List<AdminSession> sessions) {
  var hidden = 0;
  for (final s in sessions) {
    final sent = s.rows.where((r) => r.state == 'pending').length;
    hidden += math.max(0, (s.counts['pending'] ?? 0) - sent);
  }
  return hidden;
}

/// All task rows of all sessions plus the tasks the computer did not send.
int adminTaskTotal(List<AdminSession> sessions) {
  final rows = sessions.fold<int>(0, (n, s) => n + s.rows.length);
  return rows + adminHiddenTasks(sessions);
}

/// The groups of the task list, in the order they are shown.
enum AdminTaskGroup {
  waitsYou,
  testers,
  designer,
  working,
  release,
  notStarted,
  later,
}

/// The group of [row]: who it waits for wins over its state. A value this
/// app does not know counts as none, so the state decides.
AdminTaskGroup adminTaskGroup(AdminTaskRow row) {
  return switch (row.waits) {
    'you' => AdminTaskGroup.waitsYou,
    'testers' => AdminTaskGroup.testers,
    'designer' => AdminTaskGroup.designer,
    'release' => AdminTaskGroup.release,
    // 'others' comes from an older computer and means the same as 'later'.
    'later' || 'others' => AdminTaskGroup.later,
    _ =>
      row.state == 'pending'
          ? AdminTaskGroup.notStarted
          : AdminTaskGroup.working,
  };
}

/// The whole task list as the Tasks page shows it.
final class AdminTaskBoard {
  const AdminTaskBoard({
    required this.rows,
    required this.counts,
    required this.todo,
    required this.waitsKnown,
  });

  /// Only groups with rows.
  final Map<AdminTaskGroup, List<AdminTaskRow>> rows;

  /// Only groups above 0; never below the rows held.
  final Map<AdminTaskGroup, int> counts;
  final List<String> todo;

  /// False when the computer does not say who a task waits for (old, or nothing read).
  final bool waitsKnown;

  int count(AdminTaskGroup g) => counts[g] ?? 0;
  int get total => counts.values.fold(0, (a, b) => a + b);
}

/// [parts] are the fields of the 'tasklist' items; with none, the dashboard's
/// [sessions] are used.
AdminTaskBoard adminTaskBoard(
  List<AdminSession> sessions,
  List<Map<String, Object?>> parts,
) {
  var source = sessions;
  if (parts.isNotEmpty) {
    int part(Map<String, Object?> p) => p['part'] is int ? p['part'] as int : 0;
    final sorted = [...parts]..sort((a, b) => part(a).compareTo(part(b)));
    source = [
      AdminSession.fromFields({
        'rows': [
          for (final p in sorted)
            if (p['rows'] case final List<Object?> r) ...r,
        ],
        'groups': sorted.first['groups'],
      }),
    ];
  }

  final rows = <AdminTaskGroup, List<AdminTaskRow>>{};
  final counts = <AdminTaskGroup, int>{};
  void add(AdminTaskGroup g, int n) => counts[g] = (counts[g] ?? 0) + n;
  for (final s in source) {
    for (final row in s.rows) {
      rows.putIfAbsent(adminTaskGroup(row), () => []).add(row);
    }
    if (s.groups.isNotEmpty) {
      s.groups.forEach(add);
    } else {
      for (final row in s.rows) {
        add(adminTaskGroup(row), 1);
      }
      final hidden = adminHiddenTasks([s]);
      if (hidden > 0) add(AdminTaskGroup.notStarted, hidden);
    }
  }
  for (final e in rows.entries) {
    if ((counts[e.key] ?? 0) < e.value.length) counts[e.key] = e.value.length;
  }

  return AdminTaskBoard(
    rows: rows,
    counts: counts,
    todo: [for (final s in sessions) ...s.todo],
    waitsKnown:
        parts.isNotEmpty ||
        sessions.any((s) => s.groups.isNotEmpty) ||
        (sessions.isNotEmpty && counts.isEmpty),
  );
}

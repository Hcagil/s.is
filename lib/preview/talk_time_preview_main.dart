import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../features/admin_panels/application/admin_files_controller.dart';
import '../features/admin_panels/application/admin_panels_controller.dart';
import '../features/admin_panels/application/admin_panels_state.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/admin_file_rules.dart';
import '../features/admin_panels/domain/admin_item.dart';
import '../features/admin_panels/domain/admin_snapshot.dart';
import '../features/admin_panels/presentation/admin_panels_screen.dart';
import '../features/admin_panels/presentation/admin_photo_viewer.dart';
import '../features/chat/application/chat_controllers.dart';
import '../l10n/app_localizations.dart';
import 'talk_preview_data.dart';
import 'talk_preview_fakes.dart';

// Web preview: the real Admin Panels Talk tab with fake data (message times, day lines, order, file cards, conversation list times).

const double _textScale = 0.85;

class _FakeController extends AdminPanelsController {
  @override
  AdminPanelsState build() => AdminPanelsState(
    gate: AdminGate.ready,
    conn: AdminConn.connected,
    hasSnapshot: true,
    seen: const {},
    snapshot: AdminSnapshot.full(_items(), cursor: 99, truncated: false),
  );

  @override
  Future<void> open(String unlockReason) async {}

  @override
  void setForeground(bool on) {}

  @override
  void markSeen(String tab) {}

  @override
  Future<void> reconnect() async {}

  @override
  bool lock() => false;

  @override
  Future<bool> talkAboutQuestion(String id) async {
    state = state.copyWith(talkOpenConv: 'c-97');
    return true;
  }

  @override
  Future<Null> answerQuestion(String id, String answer) async {
    state = state.copyWith(sentQuestions: {...state.sentQuestions, id});
  }
}

/// Unix seconds of a local clock time [days] days ago.
int _t(int days, int h, int m, [int s = 0]) {
  final n = DateTime.now();
  return DateTime(
        n.year,
        n.month,
        n.day - days,
        h,
        m,
        s,
      ).millisecondsSinceEpoch ~/
      1000;
}

int _n = 0;

AdminItem _conv(String id, String topic, int at) {
  _n++;
  return AdminItem(
    id: 'c:$id',
    kind: 'talk',
    seq: _n,
    removed: false,
    fields: {
      'conv': true,
      'id': id,
      'topic': topic,
      'at': at,
      'unread': false,
      'waiting': 0,
    },
  );
}

AdminItem _msg(
  String id,
  String conv,
  String from,
  String text,
  int at, {
  int? sent,
  int? seq,
  String? fileId,
}) {
  _n++;
  return AdminItem(
    id: 'm:$id',
    kind: 'talk',
    seq: _n,
    removed: false,
    fields: {
      'id': id,
      'at': at,
      'from': from,
      'text': text,
      'conv': conv,
      'sent': ?sent,
      'seq': ?seq,
      'file_id': ?fileId,
    },
  );
}

List<AdminFileEntry> _files() => [
  AdminFileEntry(
    id: 'm-21',
    dir: AdminFileDir.down,
    name: 'report.pdf',
    size: 2048,
    state: AdminFileState.ready,
    at: _t(1, 14, 2, 30) * 1000,
    conv: 'c-1',
  ),
  AdminFileEntry(
    id: 'm-25',
    dir: AdminFileDir.down,
    name: 'old.zip',
    size: 100,
    state: AdminFileState.expired,
    at: _t(1, 15, 0) * 1000,
    conv: 'c-1',
  ),
  AdminFileEntry(
    id: 'u-1',
    dir: AdminFileDir.up,
    name: 'screenshot.png',
    size: 51200,
    state: AdminFileState.sent,
    at: _t(0, 8, 50) * 1000,
    conv: 'c-1',
  ),
];

int _lastYear() =>
    DateTime(DateTime.now().year - 1, 12, 18, 10).millisecondsSinceEpoch ~/
    1000;

List<AdminItem> _items() => [
  _conv('c-1', 'Time and order demo', _t(0, 8, 49)),
  _conv('c-2', 'Yesterday only', _t(1, 22, 15)),
  _conv('c-3', 'Ten days ago', _t(10, 11, 30)),
  _conv('c-4', 'Last year', _lastYear()),
  _conv('c-5', 'Files in Talk', _t(0, 9, 13)),
  AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {'bridge_uid': '12345678-1234-1234-1234-123456789abc'},
  ),
  _msg(
    'm-10',
    'c-1',
    'manager',
    'Two days ago, from the computer.',
    _t(2, 9, 15),
  ),
  _msg('m-11', 'c-1', 'owner', 'Two days ago, my answer.', _t(2, 9, 16)),
  _msg(
    'm-20',
    'c-1',
    'owner',
    'Can you send me the report?',
    _t(1, 14, 2, 12),
    sent: _t(1, 14, 2, 10),
    seq: 5,
  ),
  _msg(
    'm-21',
    'c-1',
    'manager',
    "[file sent to the owner's phone] report.pdf (2048 bytes)",
    _t(1, 14, 2, 31),
    sent: _t(1, 14, 2, 30),
    seq: 6,
  ),
  _msg(
    'm-22',
    'c-1',
    'manager',
    'Same second, running number 8: shown second.',
    _t(1, 14, 5),
    sent: _t(1, 14, 5),
    seq: 8,
  ),
  _msg(
    'm-23',
    'c-1',
    'owner',
    'Same second, running number 7: shown first.',
    _t(1, 14, 5),
    sent: _t(1, 14, 5),
    seq: 7,
  ),
  _msg(
    'm-25',
    'c-1',
    'manager',
    "[file sent to the owner's phone] old.zip (100 bytes)",
    _t(1, 15, 0),
    sent: _t(1, 15, 0),
    seq: 9,
  ),
  _msg(
    'm-30',
    'c-1',
    'manager',
    'Old answer copy 1 (no sent time).',
    _t(0, 8, 7, 1),
  ),
  _msg(
    'm-31',
    'c-1',
    'owner',
    'Old answer copy 2 (same second, no sent time).',
    _t(0, 8, 7, 1),
  ),
  _msg(
    'm-32',
    'c-1',
    'owner',
    'Old answer copy 3 (same second, no sent time).',
    _t(0, 8, 7, 1),
  ),
  _msg(
    'm-40',
    'c-1',
    'owner',
    'Sent at 08:49, the computer got it 15 seconds later.',
    _t(0, 8, 49, 28),
    sent: _t(0, 8, 49, 13),
    seq: 12,
  ),
  _msg(
    'm-42',
    'c-1',
    'owner',
    "[file from the owner's phone] screenshot.png (51200 bytes, image/png) saved",
    _t(0, 8, 50, 5),
    sent: _t(0, 8, 50),
    seq: 13,
  ),
  _msg(
    'm-45',
    'c-1',
    'manager',
    'Answer from the computer.',
    _t(0, 8, 51),
    sent: _t(0, 8, 51),
    seq: 14,
  ),
  _msg('m-60', 'c-2', 'manager', 'Late talk yesterday.', _t(1, 22, 15)),
  _msg('m-70', 'c-3', 'manager', 'An older talk.', _t(10, 11, 30)),
  _msg('m-80', 'c-4', 'manager', 'A talk from last year.', _lastYear()),
  _msg(
    'm-100',
    'c-5',
    'manager',
    "[file sent to the owner's phone] photo.png (184000 bytes)",
    _t(0, 9, 1),
    sent: _t(0, 9, 1),
    seq: 20,
  ),
  _msg(
    'm-101',
    'c-5',
    'manager',
    "[file sent to the owner's phone] clip.mp4 (4200000 bytes)",
    _t(0, 9, 2),
    sent: _t(0, 9, 2),
    seq: 21,
  ),
  _msg(
    'm-102',
    'c-5',
    'manager',
    "[file sent to the owner's phone] report.pdf (2048 bytes)",
    _t(0, 9, 3),
    sent: _t(0, 9, 3),
    seq: 22,
  ),
  _msg(
    'm-103',
    'c-5',
    'manager',
    "[file sent to the owner's phone] notes.txt (300 bytes)",
    _t(0, 9, 4),
    sent: _t(0, 9, 4),
    seq: 23,
  ),
  _msg(
    'm-104',
    'c-5',
    'manager',
    "[file sent to the owner's phone] archive.zip (9000000 bytes)",
    _t(0, 9, 5),
    sent: _t(0, 9, 5),
    seq: 24,
  ),
  _msg(
    'm-105',
    'c-5',
    'manager',
    "[file sent to the owner's phone] movie.mp4 (3000000 bytes)",
    _t(0, 9, 6),
    sent: _t(0, 9, 6),
    seq: 25,
  ),
  _msg(
    'm-106',
    'c-5',
    'manager',
    "[file sent to the owner's phone] broken.pdf (5000 bytes)",
    _t(0, 9, 7),
    sent: _t(0, 9, 7),
    seq: 26,
  ),
  _msg(
    'm-107',
    'c-5',
    'manager',
    "[file sent to the owner's phone] old.zip (100 bytes)",
    _t(0, 9, 8),
    sent: _t(0, 9, 8),
    seq: 27,
  ),
  _msg(
    'm-108',
    'c-5',
    'manager',
    "[file sent to the owner's phone] new.pdf (700 bytes)",
    _t(0, 9, 9),
    sent: _t(0, 9, 9),
    seq: 28,
  ),
  _msg(
    'm-120',
    'c-5',
    'owner',
    "[file from the owner's phone] from-phone.png (51200 bytes, image/png) saved",
    _t(0, 9, 10, 4),
    sent: _t(0, 9, 10),
    seq: 30,
    fileId: '1766200000000001',
  ),
];

void main() => runApp(
  ProviderScope(
    overrides: [
      adminPanelsProvider.overrideWith(_FakeController.new),
      adminFilesProvider.overrideWith(
        () => PreviewFiles([..._files(), ...previewFileEntries()]),
      ),
      adminFileActionsProvider.overrideWithValue(PreviewFileActions()),
      deviceFilesProvider.overrideWithValue(PreviewDeviceFiles()),
      adminPhotoBytesProvider.overrideWith((ref, path) => previewPhotoBytes()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      locale: const Locale('en'),
      theme: sisTheme(Brightness.dark).copyWith(
        platform: TargetPlatform.android,
        visualDensity: VisualDensity.standard,
      ),
      darkTheme: sisTheme(Brightness.dark).copyWith(
        platform: TargetPlatform.android,
        visualDensity: VisualDensity.standard,
      ),
      themeMode: ThemeMode.dark,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(_textScale)),
        child: child!,
      ),
      home: const _Root(),
    ),
  ),
);

/// Pushes the screen over an empty page, as the real app does, so the app bar shows the back arrow.
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => showAdminPanels(context),
    );
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../features/admin_panels/application/admin_panels_controller.dart';
import '../features/admin_panels/application/admin_panels_state.dart';
import '../features/admin_panels/domain/admin_item.dart';
import '../features/admin_panels/domain/admin_snapshot.dart';
import '../features/admin_panels/presentation/admin_panels_screen.dart';
import '../l10n/app_localizations.dart';

// Web preview: shows the real AdminPanelsScreen with fake data.

const double _textScale = 0.85;

// The owner's phone: status bar height in dp (79 px at 1.9 px per dp).
const double _statusBar = 41.6;

class _FakeController extends AdminPanelsController {
  @override
  AdminPanelsState build() => AdminPanelsState(
    gate: AdminGate.ready,
    conn: AdminConn.connected,
    hasSnapshot: true,
    snapshot: AdminSnapshot.full(_items, cursor: 13, truncated: false),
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

final _items = <AdminItem>[
  AdminItem(
    id: 'q:Q-S-00301',
    kind: 'question',
    seq: 1,
    removed: false,
    fields: {
      'id': 'Q-S-00301',
      'question': 'Should a group admin be able to pin two messages at once?',
      'ctx': 'Short context for Q-S-00301.',
      'kind': 'pick',
      'rec': 1,
      'answers': ['Yes', 'No'],
      'state': 'open',
      'topic': 'chat',
      'sub': 'Groups',
      'at': 1790001000,
      'conv': 'c-41',
    },
  ),
  AdminItem(
    id: 'q:Q-S-00302',
    kind: 'question',
    seq: 2,
    removed: false,
    fields: {
      'id': 'Q-S-00302',
      'question': 'Show who read a message in small groups?',
      'ctx': 'Short context for Q-S-00302.',
      'kind': 'yesno',
      'rec': null,
      'answers': ['Yes', 'No'],
      'state': 'open',
      'topic': 'chat',
      'sub': 'Groups',
      'at': 1790002000,
    },
  ),
  AdminItem(
    id: 'q:Q-M-00303',
    kind: 'question',
    seq: 3,
    removed: false,
    fields: {
      'id': 'Q-M-00303',
      'question': 'Which short description should the Play Store page use for the next update?',
      'ctx': 'The Play Store page is the first thing new people see. A short line that fits the chats and groups focus helps them decide quickly.',
      'kind': 'pick',
      'rec': 2,
      'answers': [
        'A: Calm messaging for everyday chats',
        'B: Chats, groups and notifications, made simple',
        'C: Your messages, your way',
      ],
      'state': 'open',
      'topic': 'release',
      'sub': 'Store listing',
      'at': 1790003000,
      'conv': 'c-97',
    },
  ),
  AdminItem(
    id: 'q:Q-S-00304',
    kind: 'question',
    seq: 4,
    removed: false,
    fields: {
      'id': 'Q-S-00304',
      'question': 'The next update needs clear release notes. Testers read the notes before they install a build, so the notes must say what changed in plain words. Long lists of technical items make people skip the notes and miss the changes that matter. Short sentences at the top help the most.\n\nTesters told us they use the chat list, the notification settings and the group pages the most. Those three areas should be named first in the notes. Other changes can follow in a short list below. This keeps the top of the notes useful on a small phone screen, where most testers read them.\n\nSome changes are small fixes that testers will not notice. They still matter to the team, so they can go in a separate section at the end. Choose whether the notes should lead with the top three areas or with a plain summary of every change in the build. Either choice works if it stays short and clear for the reader.',
      'ctx': 'The release notes appear on the Play Store page and inside the app. Each build has one set of notes, and the team writes them by hand. Testers often open the notes only once, so the first lines carry most of the value. A clear answer here sets the pattern for the next several updates and saves time for the whole team every week, and it helps new testers understand what changed without reading the full list.',
      'kind': 'pick',
      'rec': null,
      'answers': ['Option A', 'Option B'],
      'state': 'open',
      'topic': 'release',
      'sub': 'Store listing',
      'at': 1790004000,
    },
  ),
  AdminItem(
    id: 'q:Q-S-00305',
    kind: 'question',
    seq: 5,
    removed: false,
    fields: {
      'id': 'Q-S-00305',
      'question': 'Pick the name of the next update.',
      'ctx': 'Short context for Q-S-00305.',
      'kind': 'pick',
      'rec': 2,
      'answers': ['Option A', 'Option B', 'Change something (write what)'],
      'state': 'open',
      'topic': 'release',
      'sub': 'Update names',
      'at': 1790005000,
    },
  ),
  AdminItem(
    id: 'q:Q-S-00306',
    kind: 'question',
    seq: 6,
    removed: false,
    fields: {
      'id': 'Q-S-00306',
      'question': 'What should the top bar of the question page say when everything is answered?',
      'ctx': 'Short context for Q-S-00306.',
      'kind': 'text',
      'rec': null,
      'answers': [],
      'state': 'open',
      'topic': 'admin panels',
      'sub': 'Questions page',
      'at': 1790006000,
    },
  ),
  AdminItem(
    id: 'q:Q-S-00307',
    kind: 'question',
    seq: 7,
    removed: false,
    fields: {
      'id': 'Q-S-00307',
      'question': 'Open the Talk tab once and check the new link.',
      'ctx': 'Short context for Q-S-00307.',
      'kind': 'action',
      'rec': null,
      'answers': ['Done'],
      'state': 'open',
      'topic': 'admin panels',
      'sub': '',
      'at': 1790007000,
    },
  ),
  AdminItem(
    id: 'q:Q-S-00308',
    kind: 'question',
    seq: 8,
    removed: false,
    fields: {
      'id': 'Q-S-00308',
      'question': 'Run the weekly clean-up of old test builds now or later?',
      'ctx': 'Short context for Q-S-00308.',
      'kind': 'pick',
      'rec': 2,
      'answers': ['Now', 'Later'],
      'state': 'open',
      'topic': 'tools',
      'sub': '',
      'at': 1790008000,
    },
  ),
  AdminItem(
    id: 'q:Q-S-00309',
    kind: 'question',
    seq: 9,
    removed: false,
    fields: {
      'id': 'Q-S-00309',
      'question': 'Keep the old build cache for another week?',
      'ctx': 'Short context for Q-S-00309.',
      'kind': 'pick',
      'rec': null,
      'answers': ['Yes', 'No'],
      'state': 'waiting',
      'topic': 'tools',
      'sub': '',
      'at': 1790009000,
    },
  ),
  AdminItem(
    id: 'c:c-97',
    kind: 'talk',
    seq: 10,
    removed: false,
    fields: {
      'conv': true,
      'id': 'c-97',
      'topic': 'Update names',
      'at': 1790099000,
      'unread': false,
      'waiting': 0,
    },
  ),
  AdminItem(
    id: 'm:m-1',
    kind: 'talk',
    seq: 11,
    removed: false,
    fields: {
      'id': 'm-1',
      'at': 1790098000,
      'from': 'manager',
      'text': 'Here are the update name options.',
      'conv': 'c-97',
    },
  ),
  AdminItem(
    id: 'c:c-41',
    kind: 'talk',
    seq: 12,
    removed: false,
    fields: {
      'conv': true,
      'id': 'c-41',
      'topic': 'Groups',
      'at': 1790096000,
      'unread': false,
      'waiting': 0,
    },
  ),
  AdminItem(
    id: 'm:m-2',
    kind: 'talk',
    seq: 13,
    removed: false,
    fields: {
      'id': 'm-2',
      'at': 1790097000,
      'from': 'manager',
      'text': 'Here are the group options.',
      'conv': 'c-41',
    },
  ),
];

void main() => runApp(
  ProviderScope(
    overrides: [adminPanelsProvider.overrideWith(_FakeController.new)],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      locale: const Locale('tr'),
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
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(_textScale),
          padding: const EdgeInsets.only(top: _statusBar),
          viewPadding: const EdgeInsets.only(top: _statusBar),
        ),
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

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/secure_admin_file_store.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'admin_two_road_rig.dart';
import 'secure_channel_fake.dart';

const oldFolder = '/home/u/.private/owner-files/c-1';
const newFolder = '/home/u/.private/admin_view/owner-files/c-1';

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
}

/// A photo line as the computer sends it, the owner's own unless [from] says otherwise.
AdminItem ownLine(
  String id, {
  String from = 'owner',
  String source = 'app',
  String? fileId,
  String savedAs = 'name.jpg',
  String folder = newFolder,
  Map<String, Object?>? file,
  int seq = 2,
}) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'at': testNowSeconds,
    'from': from,
    'source': source,
    'text':
        "[file from the owner's phone] name.jpg (100 bytes, image/jpeg) saved at $folder/$savedAs",
    'conv': 'c-1',
    'file_id': ?fileId,
    'file': ?file,
  },
);

/// The pointer the computer puts on a line whose file it sends.
Map<String, Object?> photoPointer() => {
  ...testPointer(name: 'name.jpg', mime: 'image/jpeg', conv: 'c-1').toJson(),
  'kind': 'file',
  'v': 1,
};

final photoCards = find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> && k.value.startsWith('admin-file-bubble-');
});

Finder photoLine(String id) => find.byKey(ValueKey('admin-msg-$id'));

/// The real panels and files controllers and the real file list store over two fake roads.
class OwnPhotoRig {
  OwnPhotoRig(this.tester) {
    SecureChannelFake().install();
    debugDefaultTargetPlatformOverride = null;
  }

  final WidgetTester tester;
  final phone = PhoneRecord();
  late final cloud = RoadServer(phone, isDirect: false);
  late final direct = RoadServer(phone, isDirect: true);
  final snaps = FakeAdminSnapshotStore();
  final transfer = FakeAdminFileTransfer();
  DateTime now = DateTime.fromMillisecondsSinceEpoch(
    testNowSeconds * 1000,
    isUtc: true,
  );
  int _row = 1;
  late TwoRoadRail rail;
  late ProviderContainer container;

  RoadServer server(AdminRail r) => r == AdminRail.direct ? direct : cloud;

  /// Starts the app on a phone that was already on [road].
  void start(AdminRail road) {
    phone.directRail = road == AdminRail.direct;
    rail = TwoRoadRail(phone, direct)..next = road;
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(
          SwitchingAdminPanelsRepository(cloud, rail),
        ),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(snaps),
        adminClockProvider.overrideWithValue(() => now),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(SecureAdminFileStore()),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
  }

  /// The phone still lists a sent photo, but its copy of the picture is gone.
  Future<void> listSentWithoutCopy(String fileId) async {
    final saved = SecureAdminFileStore().save([
      AdminFileEntry(
        id: 'u$fileId',
        dir: AdminFileDir.up,
        name: 'name.jpg',
        size: 100,
        state: AdminFileState.sent,
        at: testNowSeconds,
        conv: 'c-1',
      ),
    ]);
    await frames();
    await saved;
  }

  /// Closes the app; [start] opens it again on the same phone.
  Future<void> stop() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }

  /// Fails unless the phone holds the line [id]: "no text line" proves nothing before it arrived.
  void expectHolds(String id) {
    final items =
        container.read(adminPanelsProvider).snapshot.toJson()['items'] as List;
    expect(
      [for (final i in items) (i as Map)['id']],
      contains('m:$id'),
      reason: 'setup: the line reached the phone',
    );
  }

  /// The computer sends a full state on [r].
  void full(AdminRail r, List<AdminItem> items) {
    _receive(r, {
      't': 'snapshot',
      'id': 's$_row',
      'part': 1,
      'parts': 1,
      'cursor': 5 + _row,
      'truncated': false,
      'items': _wire([dashboard, conversation, ...items]),
    });
  }

  /// The computer sends a change on [r].
  void delta(AdminRail r, List<AdminItem> items) {
    _receive(r, {'t': 'items', 'cursor': 5 + _row, 'items': _wire(items)});
  }

  List<Map<String, Object?>> _wire(List<AdminItem> items) => [
    for (final i in items)
      {
        'id': i.id,
        'kind': i.kind,
        'seq': i.seq,
        'removed': i.removed,
        'fields': i.fields,
      },
  ];

  // Through the real parser, as text, like a message from the computer.
  void _receive(AdminRail r, Map<String, Object?> message) {
    server(r).rows.add(
      AdminRow(
        id: _row,
        epoch: 1,
        seq: _row,
        message: parseDown(jsonEncode(message))!,
      ),
    );
    _row++;
  }

  /// A fixed number of frames: a loading picture never settles.
  Future<void> frames() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> poll() async {
    now = now.add(const Duration(seconds: 5));
    await container.read(adminPanelsProvider.notifier).refresh();
    await container.read(adminPanelsProvider.notifier).refresh();
    await frames();
  }

  Future<void> sendPhoto() async {
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        name: 'name.jpg',
        mime: 'image/jpeg',
        conv: 'c-1',
      ),
    );
    now = now.add(const Duration(seconds: 1));
    final sent = container
        .read(adminFilesProvider.notifier)
        .send(
          path: '/p/name.jpg',
          name: 'name.jpg',
          mime: 'image/jpeg',
          size: 100,
          conv: 'c-1',
        );
    await frames();
    await sent;
  }

  /// The file id the phone put in its [i]-th photo message on [r].
  String sentId(AdminRail r, int i) =>
      server(r).sent.where((m) => m['fileId'] != null).toList()[i]['fileId']
          as String;

  /// Opens the panels, the Talk tab and the conversation.
  Future<void> openConversation() async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('base-open'),
                onPressed: () => showAdminPanels(ctx),
                child: const Text('Base'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('base-open')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c-1')));
    await tester.pumpAndSettle();
  }

  static final dashboard = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {
      'working': [],
      'sessions': [],
      'bridge_uid': '11111111-2222-4333-8444-555555555555',
    },
  );

  static final conversation = AdminItem(
    id: 'c:c-1',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': 'c-1',
      'topic': 'Topic',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
      'hist_at': 1,
    },
  );
}

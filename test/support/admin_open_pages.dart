// test/support/admin_open_pages.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_actions.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../features/admin_panels/application/admin_file_fakes.dart';
import '../features/admin_panels/presentation/admin_lock_closes_pages_test.dart'
    show pages;
import '../features/admin_panels/presentation/admin_talk_computer_photo_test.dart'
    show arrive;
import 'talk_picker_host.dart';

class TextActions implements AdminFileActions {
  @override
  Future<String?> readText(String path) async => 'secret text of the file';
  @override
  Future<bool> share(String path) async => true;
  @override
  Future<bool> saveToDownloads(String path, String name) async => true;
}

class MockHandle implements PreviewHandle {
  final _failed = Completer<void>();
  @override
  Uri get entryUri => Uri.parse('http://127.0.0.1:4321/t0k/index.html');
  @override
  Future<void> get failed => _failed.future;
  @override
  Future<void> close() async {}
}

TalkPickerHost pagesHost() => TalkPickerHost(
  extra: [
    adminFileActionsProvider.overrideWithValue(TextActions()),
    previewOpenerProvider.overrideWithValue((p) async => MockHandle()),
    previewViewProvider.overrideWithValue((uri) => const Text('mock view')),
  ],
);

AdminItem _file(
  String name,
  String mime, [
  Map<String, Object?> more = const {},
]) => AdminItem(
  id: 'f1',
  kind: 'file',
  seq: 2,
  removed: false,
  fields: {
    ...testPointer(name: name, mime: mime, conv: 'c1').toJson(),
    'kind': 'file',
    'v': 1,
    ...more,
  },
);

/// Every page that can lie on top of the panels: how it opens and what shows that it is open.
final openPages =
    <
      String,
      ({Finder mark, Future<void> Function(WidgetTester, TalkPickerHost) show})
    >{
      ...pages,
      'text file': (
        mark: find.text('secret text of the file'),
        show: (t, h) async {
          h.transfer.receiveResult = const Ok('/tmp/in/a.txt');
          await arrive(t, h, _file('a.txt', 'text/plain'));
          await h.go(t, 40);
          await h.tap(t, 'file-f1');
          await h.go(t, 40);
        },
      ),
      'mock viewer': (
        mark: find.text('mock view'),
        show: (t, h) async {
          h.transfer.receiveResult = const Ok('/tmp/in/mock.zip');
          await arrive(
            t,
            h,
            _file('mock.zip', 'application/zip', {
              'view': 'preview',
              'mock': 12,
              'mockName': 'Login screen',
            }),
          );
          await h.go(t, 40);
          showAdminPreview(
            t.element(find.byKey(const ValueKey('admin-talk-input'))),
            'f1',
          );
          await h.go(t, 40);
        },
      ),
    };

const wipes = ['not the owner any more', 'unlinked', 'signed out'];
const faults = ['network fault', 'too many requests'];

/// [how] reaches the app while it is open.
Future<void> happens(WidgetTester t, TalkPickerHost h, String how) async {
  if (how == 'signed out') {
    h.emit(const SignedOut());
  } else {
    h.repo.statusResult = switch (how) {
      'unlinked' => const Ok<AdminStatus?>(
        AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
      ),
      'not the owner any more' => const Ok<AdminStatus?>(null),
      'network fault' => const Err<AdminStatus?>(
        NetworkFailure('no connection'),
      ),
      'too many requests' => const Err<AdminStatus?>(
        NetworkFailure('Too many requests'),
      ),
      _ => throw ArgumentError(how),
    };
    unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  }
  await h.go(t, 40);
}

final chatPage = find.text('Chat with Maya', skipOffstage: false);

/// Pushes a normal chat page from home; its button `chat-open` opens the panels.
Future<void> pushChat(WidgetTester t, TalkPickerHost h) async {
  unawaited(
    Navigator.of(t.element(find.byKey(const ValueKey('base-open')))).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Chat with Maya')),
          body: ElevatedButton(
            key: const ValueKey('chat-open'),
            onPressed: () => showAdminPanels(ctx),
            child: const Text('Panels'),
          ),
        ),
      ),
    ),
  );
  await h.go(t);
}

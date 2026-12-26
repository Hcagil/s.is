// SIS with invented chats and no server, for screenshots of the computer app:
//
//   flutter build linux --debug -t test/demo/main_demo.dart
//   build/linux/x64/debug/bundle/sis --lang=tr
//
// Not part of any release. The on-disk store and the encryption engine are the
// real ones (with the key in the system keyring); everything a server would
// answer is made up.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/appearance/application/appearance_controller.dart';
import 'package:sis/features/appearance/domain/appearance_settings.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/data/store/store_location.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

import 'demo_world.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  String? option(String name) => args
      .where((a) => a.startsWith('--$name='))
      .map((a) => a.substring(name.length + 3))
      .firstOrNull;
  final turkish = option('lang') == 'tr';
  final world = await DemoWorld.build(turkish: turkish);
  late DriftMessageStore built;
  runApp(
    ProviderScope(
      overrides: world.overrides(
        extra: [
          messageStoreProvider.overrideWith((ref) {
            final key = StoreKey.inGroup(null);
            built = DriftMessageStore(
              ownerId: ref.watch(currentUserIdProvider) ?? '',
              file: storeFile,
              key: key.loadOrCreate,
              deleteKey: key.delete,
            );
            ref.onDispose(built.close);
            return built;
          }),
          chatListSnapshotStoreProvider.overrideWith((ref) {
            ref.watch(messageStoreProvider);
            return DriftChatListSnapshotStore(built);
          }),
          draftStoreProvider.overrideWith((ref) {
            ref.watch(messageStoreProvider);
            return DriftDraftStore(built);
          }),
          initialAppearanceProvider.overrideWithValue(
            AppearanceSettings(
              language: turkish ? AppLanguage.tr : AppLanguage.en,
              mode: option('mode') == 'dark'
                  ? AppearanceMode.dark
                  : AppearanceMode.light,
            ),
          ),
        ],
      ),
      child: const SisApp(),
    ),
  );
  if (args.contains('--check')) unawaited(_check(built));
}

/// Prints whether the encrypted store and the encryption engine really work
/// on this computer.
Future<void> _check(DriftMessageStore store) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  try {
    final rows = await store.newest(demoChatId(1), limit: 5);
    debugPrint('demo: store open, ${rows.length} messages read back');
  } catch (e) {
    debugPrint('demo: store failed: $e');
  }
  try {
    final made = await OlmKeyEngine().create();
    debugPrint('demo: engine made an identity key: ${made.identityKey}');
  } catch (e) {
    debugPrint('demo: engine failed: $e');
  }
}

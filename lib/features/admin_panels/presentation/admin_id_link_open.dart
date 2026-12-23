import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_marks.dart';
import 'admin_decided_page.dart';
import 'admin_english.dart';
import 'admin_preview_page.dart';
import 'admin_questions_view.dart';

/// Opens the admin item behind an id that was tapped in a Talk message.
///
/// A `Mock-M-` id opens the newest preview file for that mock and marks it
/// as seen. If no such file exists, nothing happens. Any other id opens the
/// admin question page for that id.
void openAdminIdLink(BuildContext context, WidgetRef ref, String id) {
  if (id.startsWith('Mock-M-')) {
    final n = int.tryParse(id.substring('Mock-M-'.length));
    if (n == null) return;
    AdminFileEntry? newest;
    for (final e in ref.read(adminFilesProvider)) {
      if (e.opensPreview &&
          e.mock == n &&
          (newest == null || e.at > newest.at)) {
        newest = e;
      }
    }
    if (newest != null) {
      ref
          .read(adminPanelsProvider.notifier)
          .markMockSeen(adminMockMark(newest));
      unawaited(showAdminPreview(context, newest.id));
    }
    return;
  }
  // The snapshot's decided list never holds a number that is still open.
  final decided = ref.read(adminPanelsProvider).snapshot.decided;
  unawaited(
    decided.any((d) => d.id == id)
        ? pushAdminDecided(context, id)
        : pushAdminQuestion(context, id),
  );
}

/// Pushes a full page that shows the admin question with the given [id].
Future<void> pushAdminQuestion(BuildContext context, String id) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => adminEnglish(
        context,
        Scaffold(
          backgroundColor: SisBrand.of(context).background,
          body: SafeArea(child: AdminQuestionsView(onlyQuestionId: id)),
        ),
      ),
    ),
  );
}

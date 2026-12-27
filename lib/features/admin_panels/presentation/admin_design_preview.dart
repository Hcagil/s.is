import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_design_marks.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_mock_about.dart';
import '../domain/preview_viewer.dart';
import 'admin_answer_status.dart';

/// The web view for a preview with marks (the real one is set in main.dart).
final previewMarksViewProvider =
    Provider<
      Widget Function(
        Uri entryUri,
        void Function(int subject, String marks) onMarks,
      )
    >(
      (ref) =>
          (_, _) => const SizedBox.shrink(),
    );

/// A preview whose screens the owner marks right or wrong: keeps the marks on
/// the phone and sends one line per finished subject, only on his tap.
class AdminDesignPreview extends ConsumerStatefulWidget {
  const AdminDesignPreview({
    super.key,
    required this.handle,
    required this.entryId,
  });

  final PreviewMarksHandle handle;
  final String entryId;

  @override
  ConsumerState<AdminDesignPreview> createState() => _AdminDesignPreviewState();
}

class _AdminDesignPreviewState extends ConsumerState<AdminDesignPreview> {
  late final List<AdminDesignSubject> _subjects = widget.handle.subjects!;
  late final AdminFileEntry? _entry = ref
      .read(adminFilesProvider)
      .where((e) => e.id == widget.entryId)
      .firstOrNull;
  final _marks = <int, String>{};
  final _sent = <int, String>{};
  Uri? _uri;
  int _last = 0;
  String? _answerId;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  String _key(int n, {bool sent = false}) =>
      adminDesignMarksKey(_entry!.mock!, _entry.version, n, sent: sent);

  Future<void> _load() async {
    final drafts = ref.read(adminDraftsProvider);
    for (var n = 1; n <= _subjects.length; n++) {
      final kept = await drafts.read(_key(n));
      if (adminDesignMarksOk(kept, _subjects[n - 1].screens)) _marks[n] = kept;
      _sent[n] = await drafts.read(_key(n, sent: true));
    }
    if (!mounted) return;
    // Set once: a changed address would load the page again.
    setState(() {
      _uri = widget.handle.entryUri.replace(
        fragment: adminDesignMarksFragment(_marks),
      );
    });
  }

  /// From the page, so untrusted: anything that does not fit is dropped.
  void _onMarks(int n, String marks) {
    if (!mounted ||
        n < 1 ||
        n > _subjects.length ||
        !adminDesignMarksOk(marks, _subjects[n - 1].screens)) {
      return;
    }
    setState(() {
      _marks[n] = marks;
      _last = n;
    });
    unawaited(ref.read(adminDraftsProvider).keep(_key(n), marks));
  }

  /// The finished subject still to be sent: the last marked one first.
  int? _pending() {
    for (final n in [_last, for (var i = 1; i <= _subjects.length; i++) i]) {
      final marks = _marks[n];
      if (marks != null && !marks.contains('-') && marks != _sent[n]) return n;
    }
    return null;
  }

  Future<void> _send(int n) async {
    final entry = _entry;
    if (entry == null || entry.conv == null || _sending) return;
    setState(() => _sending = true);
    final panels = ref.read(adminPanelsProvider.notifier);
    final drafts = ref.read(adminDraftsProvider);
    final marks = _marks[n]!;
    final sentKey = _key(n, sent: true);
    final id = panels.newAnswerId();
    final failure = await panels.sendTalk(
      adminDesignMarksText(_subjects[n - 1].name, marks),
      conv: entry.conv,
      about: AdminMockAbout.fromEntry(entry),
      answerId: id,
    );
    if (failure == null) await drafts.keep(sentKey, marks);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (failure == null) {
        _sent[n] = marks;
        _answerId = id;
      }
    });
    if (failure != null) {
      showSisNotice(
        context,
        AppLocalizations.of(context).adminSendFailed,
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uri;
    if (uri == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: SisProgressLine(),
      );
    }
    final answer = ref.watch(
      adminPanelsProvider.select(
        (s) => s.answers
            .where((a) => a.message['answer_id'] == _answerId)
            .firstOrNull,
      ),
    );
    final n = _entry?.conv == null ? null : _pending();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: ref.read(previewMarksViewProvider)(uri, _onMarks)),
        // "Not sent" and Resend, the same line as everywhere else.
        if (answer != null) AdminAnswerStatusLine(answer: answer, bare: true),
        if (n != null)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('admin-marks-send'),
                  onPressed: _sending ? null : () => _send(n),
                  child: Text(
                    AppLocalizations.of(context)
                        .adminMarksSend(_subjects[n - 1].name),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

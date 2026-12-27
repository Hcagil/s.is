import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_design_marks.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_marks.dart';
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
    required this.onGone,
  });

  final PreviewMarksHandle handle;
  final String entryId;

  /// The file entry is gone: there is nothing to keep marks under.
  final VoidCallback onGone;

  @override
  ConsumerState<AdminDesignPreview> createState() => _AdminDesignPreviewState();
}

class _AdminDesignPreviewState extends ConsumerState<AdminDesignPreview>
    with WidgetsBindingObserver {
  late final List<AdminDesignSubject> _subjects = widget.handle.subjects!;
  late final AdminFileEntry? _entry = ref
      .read(adminFilesProvider)
      .where((e) => e.id == widget.entryId)
      .firstOrNull;
  late final AdminDrafts _drafts = ref.read(adminDraftsProvider);
  final _marks = <int, String>{};
  final _sent = <int, String>{};
  Uri? _uri;
  int _last = 0;
  int? _sentNow;
  bool _sending = false;
  late final int _openedClears;
  Timer? _latest;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _drafts; // read now: dispose() may not use ref
    _openedClears = ref.read(adminPanelsProvider.notifier).clearCount;
    if (_entry?.mock == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onGone();
      });
      return;
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _latest?.cancel();
    unawaited(_drafts.flush());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_drafts.flush());
  }

  bool get _ready => ref.read(adminPanelsProvider).gate == AdminGate.ready;

  String _key(int n, {bool sent = false}) => adminDesignMarksKey(
    _entry!.mock!,
    _entry.version,
    n,
    entryId: widget.entryId,
    sent: sent,
  );

  /// A newer version was opened: the older ones' marks go.
  Future<void> _dropOlder() async {
    final mock = _entry!.mock!;
    // The open version and any newer one the phone knows stay.
    final stay = [
      _entry,
      for (final e in ref.read(adminFilesProvider))
        if (e.mock == mock && adminSentAfter(e, _entry)) e,
    ];
    for (final sent in [false, true]) {
      final prefix = adminDesignMarksPrefix(mock, sent: sent);
      await _drafts.prune(prefix, {
        for (final e in stay)
          for (var n = 1; n <= 40; n++)
            adminDesignMarksKey(
              mock,
              e.version,
              n,
              entryId: e.id,
              sent: sent,
            ).substring(prefix.length),
      });
    }
  }

  Future<void> _load() async {
    await _dropOlder();
    for (var n = 1; n <= _subjects.length; n++) {
      final kept = await _drafts.read(_key(n));
      if (adminDesignMarksOk(kept, _subjects[n - 1].screens)) _marks[n] = kept;
      _sent[n] = await _drafts.read(_key(n, sent: true));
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
    // Unchanged marks: nothing to do, however often the page says so.
    if (!_ready || _marks[n] == marks) return;
    // A new link since the page was opened: its marks belong to nobody.
    if (ref.read(adminPanelsProvider.notifier).clearCount != _openedClears) {
      return;
    }
    setState(() {
      _marks[n] = marks;
      _last = n;
    });
    // Collected: written after half a second of quiet, and on close.
    unawaited(_drafts.write(_key(n), marks));
    // A page that never goes quiet is still written within five seconds.
    _latest ??= Timer(const Duration(seconds: 5), () {
      _latest = null;
      unawaited(_drafts.flush());
    });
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
    if (entry == null || entry.conv == null || _sending || !_ready) return;
    setState(() => _sending = true);
    final panels = ref.read(adminPanelsProvider.notifier);
    final wiped = panels.wipeCount;
    final cleared = panels.clearCount;
    final marks = _marks[n]!;
    final sentKey = _key(n, sent: true);
    final failure = adminUnshown(
      await panels.sendTalk(
        adminDesignMarksText(_subjects[n - 1].name, marks),
        conv: entry.conv,
        about: AdminMockAbout.fromEntry(entry),
      ),
    );
    // A sign-out or a new link during the send empties the store: stay out.
    if (failure == null &&
        panels.wipeCount == wiped &&
        panels.clearCount == cleared) {
      await _drafts.keep(sentKey, marks);
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (failure == null) {
        _sent[n] = marks;
        _sentNow = n;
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
    final answers = ref.watch(adminPanelsProvider.select((s) => s.answers));
    final n = _entry?.conv == null ? null : _pending();
    // Status lines for every subject whose marks were sent and not changed since.
    // They come from the answers list, so they survive closing and reopening the page.
    final statusLines = <Widget>[];
    final linedSubjects = <int>{};
    for (var i = 1; i <= _subjects.length; i++) {
      final marks = _sent[i];
      if (marks == null || marks.isEmpty || _marks[i] != marks) continue;
      final text = adminDesignMarksText(_subjects[i - 1].name, marks);
      final reply = answers
          .where(
            (a) =>
                a.kind == 'talk' &&
                a.conv == _entry?.conv &&
                a.message['text'] == text,
          )
          .lastOrNull;
      if (reply == null || reply.status == AdminAnswerStatus.sent) continue;
      linedSubjects.add(i);
      statusLines.add(
        AdminAnswerStatusLine(
          key: ValueKey('admin-marks-line-$i'),
          answer: reply,
          bare: true,
          marksName: _subjects[i - 1].name,
        ),
      );
    }
    // "Marks sent" for the last send, only if its subject has no status line.
    final sent = _sentNow;
    if (sent != null &&
        _marks[sent] == _sent[sent] &&
        !linedSubjects.contains(sent)) {
      statusLines.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(
            AppLocalizations.of(context)
                .adminMarksSent(_subjects[sent - 1].name),
            key: const ValueKey('admin-marks-sent'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: ref.read(previewMarksViewProvider)(uri, _onMarks)),
        // "Not sent" and Resend, the same line as everywhere else.
        if (statusLines.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.25,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: statusLines,
              ),
            ),
          ),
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

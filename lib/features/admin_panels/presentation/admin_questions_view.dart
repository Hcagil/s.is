import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_models.dart';
import '../domain/admin_question_groups.dart';
import '../domain/admin_write_option.dart';
import 'admin_question_group_header.dart';
import 'admin_question_page.dart';
import 'admin_question_row.dart';
import 'admin_questions_pager.dart';
import 'admin_send_button.dart';
import 'admin_answer_status.dart';

class AdminQuestionsView extends ConsumerStatefulWidget {
  const AdminQuestionsView({super.key, this.onOpenTalk, this.onQuestionPage});

  /// Called when a conversation is opened in the Talk tab: the screen switches to it.
  final VoidCallback? onOpenTalk;

  /// Called with true when a question page opens, false when it closes.
  final ValueChanged<bool>? onQuestionPage;

  @override
  ConsumerState<AdminQuestionsView> createState() => _AdminQuestionsViewState();
}

class _AdminQuestionsViewState extends ConsumerState<AdminQuestionsView> {
  late final AdminDrafts _drafts;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(adminDraftsProvider); // read now: dispose cannot use ref
  }

  final Set<String> _restored = {};
  final Map<String, int> _sel = {};
  final Map<String, TextEditingController> _ctl = {};
  bool _sending = false;
  final Set<String> _saved = {}; // written answers saved with Save
  final _talking = <String>{};
  List<AdminQuestion> _pageable = const [];
  List<AdminQuestion> _pageList = const [];
  int? _page;
  int _pagerGen = 0; // new value = the pager restarts on _page

  TextEditingController _controller(String id) =>
      _ctl.putIfAbsent(id, TextEditingController.new);

  void _restore(AdminQuestion q) {
    if (!_restored.add(q.id)) return;
    unawaited(
      _drafts.read(adminQuestionDraftKey(q.id)).then((t) {
        final c = _controller(q.id);
        if (!mounted || t.isEmpty || c.text.isNotEmpty) return;
        c.text = t;
        if (q.kind != 'action' && q.kind != 'text' && !_sel.containsKey(q.id)) {
          _sel[q.id] = q.answers.length;
        }
        setState(() {});
      }),
    );
  }

  String? _answerOf(AdminQuestion q) {
    final sel = _sel[q.id] ?? -1;
    final typed = _controller(q.id).text.trim();
    if (q.kind == 'action') {
      return sel == 0
          ? (q.answers.isNotEmpty ? q.answers.first : 'done')
          : null;
    }
    if (q.kind == 'text') {
      return typed.isEmpty || !_saved.contains(q.id) ? null : typed;
    }
    if (sel >= 0 && sel < q.answers.length) {
      if (!adminAnswerAsksToWrite(q.answers[sel])) return q.answers[sel];
      return typed.isEmpty || !_saved.contains(q.id)
          ? null
          : '${q.answers[sel]}: $typed';
    }
    if (sel == q.answers.length) {
      return typed.isEmpty || !_saved.contains(q.id) ? null : typed;
    }
    return null;
  }

  @override
  void dispose() {
    unawaited(_drafts.flush());
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);

    if (!s.hasSnapshot) {
      return const Align(
        alignment: Alignment.topCenter,
        child: SisProgressLine(),
      );
    }

    final list = List<AdminQuestion>.from(s.snapshot.questions)
      ..sort((a, b) {
        final c = b.at.compareTo(a.at);
        return c != 0 ? c : b.id.compareTo(a.id);
      });

    if (list.isEmpty) {
      return Center(child: Text(l.adminQuestionsEmpty));
    }

    for (final q in list) {
      _restore(q);
    }

    _pageable = [
      for (final t in groupAdminQuestions(list))
        for (final sub in t.subs)
          for (final q in sub.questions)
            if (!q.waiting && !s.sentQuestions.contains(q.id)) q,
    ];

    if (_page != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closePage();
        },
        child: AdminQuestionsPager(
          key: ValueKey('admin-questions-pager-$_pagerGen'),
          questions: _pageList,
          initialPage: _page!,
          answeredCount: _pageList.where((q) => _answerOf(q) != null).length,
          sendBuilder: (context, cur) => _sendFor(
            _pageList.where((x) => x.topic == cur.topic && x.sub == cur.sub),
            s,
            needAll: false,
          ),
          onBack: _closePage,
          endBuilder: (context) => _endList(s),
          pageBuilder: (context, q, advance) => AdminQuestionPage(
            question: q,
            selected: _sel[q.id] ?? -1,
            saved: _saved.contains(q.id),
            controller: _controller(q.id),
            onSelected: (i) => setState(() {
              _sel[q.id] = i;
              // Tapping Other again reopens the saved text for editing.
              if (i == q.answers.length || q.kind == 'text') {
                _saved.remove(q.id);
              }
            }),
            onTextChanged: () {
              _saved.remove(q.id);
              unawaited(
                _drafts.write(
                  adminQuestionDraftKey(q.id),
                  _controller(q.id).text,
                ),
              );
              setState(() {});
            },
            onAdvance: () {
              if (!_subComplete(q)) advance();
            },
            onSave: () => setState(() => _saved.add(q.id)),
            onTalk: _managerQuestion.hasMatch(q.id) ? () => _talk(q.id) : null,
            onOpenConv: q.conv == null
                ? null
                : () {
                    _closePage();
                    _openConv(q.conv!);
                  },
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l.adminQuestionNewestFirst,
                  style: TextStyle(color: SisBrand.of(context).muted),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: const PageStorageKey('admin-questions-list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            children: _groups(list, s),
          ),
        ),
      ],
    );
  }

  /// The Send button of one group (a sub, or the no-sub group of a topic): it
  /// sends only the saved answers of [qs]. List: tappable when one is saved.
  /// Page ([needAll]): tappable only when every open question of the group is
  /// saved. Green when all are.
  Widget _sendFor(
    Iterable<AdminQuestion> qs,
    AdminPanelsState s, {
    required bool needAll,
    Key? key,
    bool fromEnd = false,
  }) {
    final open = qs
        .where((q) => !q.waiting && !s.sentQuestions.contains(q.id))
        .toList();
    final ready = open.where((q) => _answerOf(q) != null).toList();
    final complete = open.isNotEmpty && ready.length == open.length;
    final can = needAll ? complete : ready.isNotEmpty;
    return AdminSendButton(
      key: key,
      count: ready.length,
      complete: complete,
      onPressed: can && !_sending ? () => _send(ready, fromEnd: fromEnd) : null,
    );
  }

  List<Widget> _groups(List<AdminQuestion> list, AdminPanelsState s) {
    String cap(String x) => x.isEmpty ? x : x[0].toUpperCase() + x.substring(1);
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    final out = <Widget>[];
    final done = <Widget>[]; // fully sent groups go to the bottom
    for (final topic in groupAdminQuestions(list)) {
      for (final sub in topic.subs) {
        final gKey = adminSubKey(topic.name, sub.name);
        final sendKey = sub.name.isEmpty
            ? ValueKey('admin-send-topic-${topic.name}')
            : ValueKey('admin-send-sub-$gKey');
        final open = sub.questions
            .where((q) => !q.waiting && !s.sentQuestions.contains(q.id))
            .toList();
        final unanswered = open.where((q) => _answerOf(q) == null).length;
        final children = <Widget>[
          AdminQuestionGroupHeader(
            key: ValueKey('admin-question-group-$gKey'),
            title: sub.name.isEmpty
                ? cap(topic.name)
                : '${cap(topic.name)} · ${sub.name}',
            line: open.isEmpty
                ? l.adminQuestionsSent
                : unanswered > 0
                ? l.adminQuestionCountText(unanswered)
                : l.adminQuestionsReadyToSend,
            send: open.isEmpty
                ? null
                : _sendFor(sub.questions, s, needAll: false, key: sendKey),
          ),
          Divider(height: 1, thickness: 1, color: t.line),
        ];
        for (var i = 0; i < sub.questions.length; i++) {
          if (i > 0) {
            children.add(
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: t.line,
              ),
            );
          }
          children.addAll(_rows(sub.questions[i], s));
        }
        (open.isEmpty ? done : out).add(
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: t.surface,
              border: Border.all(color: t.line),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        );
      }
    }
    return [...out, ...done];
  }

  /// The last page: each topic group with answered, unsent answers and its own
  /// Send button below it (owner Q-M-00540); none left: says so.
  Widget _endList(AdminPanelsState s) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    String cap(String x) => x.isEmpty ? x : x[0].toUpperCase() + x.substring(1);
    final rows = <Widget>[];
    for (final topic in groupAdminQuestions(_pageList)) {
      for (final sub in topic.subs) {
        final open = sub.questions.where(
          (q) => !s.sentQuestions.contains(q.id),
        );
        if (!open.any((q) => _answerOf(q) != null)) continue;
        final gKey = adminSubKey(topic.name, sub.name);
        rows.addAll([
          Text(
            sub.name.isEmpty
                ? cap(topic.name)
                : '${cap(topic.name)} · ${sub.name}',
            textAlign: TextAlign.center,
            style: text.titleSmall,
          ),
          const SizedBox(height: 8),
          _sendFor(
            sub.questions,
            s,
            needAll: false,
            fromEnd: true,
            key: ValueKey('admin-end-send-$gKey'),
          ),
          const SizedBox(height: 16),
        ]);
      }
    }
    if (rows.isEmpty) {
      return Text(
        l.adminQuestionsAllSent,
        key: const ValueKey('admin-end-all-sent'),
        textAlign: TextAlign.center,
      );
    }
    return Column(
      children: [
        Text(
          l.adminQuestionsNotSentYet,
          key: const ValueKey('admin-end-not-sent'),
          style: text.titleMedium,
        ),
        const SizedBox(height: 12),
        ...rows,
      ],
    );
  }

  // One status per question: 'sending' wins until the computer marks it waiting.
  List<Widget> _rows(AdminQuestion q, AdminPanelsState s) {
    _restore(q);
    final a = s.latestAnswer('question', id: q.id);
    final sending =
        a != null && a.status == AdminAnswerStatus.sending && !q.waiting;
    return [
      AdminQuestionRow(
        key: ValueKey('admin-question-${q.id}'),
        question: q,
        waiting: !sending && (q.waiting || s.sentQuestions.contains(q.id)),
        answerText: (q.waiting || s.sentQuestions.contains(q.id))
            ? null
            : _answerOf(q),
        onTap: () => _openPage(q),
        onOpenConv: q.conv == null ? null : () => _openConv(q.conv!),
      ),
      if (a != null && (a.status != AdminAnswerStatus.sending || !q.waiting))
        AdminAnswerStatusLine(key: ValueKey('admin-answer-${q.id}'), answer: a),
    ];
  }

  void _openPage(AdminQuestion q) {
    final i = _pageable.indexWhere((x) => x.id == q.id);
    if (i < 0) return;
    setState(() {
      _pageList = List.of(_pageable);
      _page = i;
    });
    widget.onQuestionPage?.call(true);
  }

  /// Every open question of [q]'s sub is saved (the page then stays, so the
  /// owner sees the green Send).
  bool _subComplete(AdminQuestion q) => _pageList
      .where((x) => x.topic == q.topic && x.sub == q.sub)
      .every((x) => _answerOf(x) != null);

  /// After a Send from a page: answers left unsent in other groups: the list
  /// (Q-M-00539); else the next unanswered question after that sub (list
  /// order); none left: the last page. Nothing left: the list.
  void _afterPageSend(Set<String> sent, {bool fromEnd = false}) {
    final old = _pageList;
    final first = old.firstWhere((q) => sent.contains(q.id));
    final last = old.lastIndexWhere(
      (q) => q.topic == first.topic && q.sub == first.sub,
    );
    final next = [
      for (final q in old)
        if (!sent.contains(q.id)) q,
    ];
    if (next.isEmpty) {
      _closePage();
      return;
    }
    // Sent from the last page: stay there, the sent topic leaves its list.
    if (fromEnd) {
      setState(() {
        _pageList = next;
        _page = next.length;
        _pagerGen++;
      });
      return;
    }
    // Other topics still hold answered, unsent answers: back to the list.
    if (next.any((q) => _answerOf(q) != null)) {
      _closePage();
      return;
    }
    final after = old
        .skip(last + 1)
        .where((q) => !sent.contains(q.id) && _answerOf(q) == null)
        .firstOrNull;
    setState(() {
      _pageList = next;
      _page = after == null
          ? next.length
          : next.indexWhere((q) => q.id == after.id);
      _pagerGen++;
    });
  }

  void _closePage() {
    setState(() => _page = null);
    widget.onQuestionPage?.call(false);
  }

  static final _managerQuestion = RegExp(r'^Q-M-\d{5}$');

  Future<void> _talk(String id) async {
    if (!_talking.add(id)) return;
    final ok = await ref
        .read(adminPanelsProvider.notifier)
        .talkAboutQuestion(id);
    _talking.remove(id);
    if (!mounted) return;
    if (!ok) {
      showSisNotice(
        context,
        AppLocalizations.of(context).adminQuestionTalkFailed,
        isError: true,
      );
      return;
    }
    _closePage();
    widget.onOpenTalk?.call();
  }

  void _openConv(String conv) {
    ref.read(adminPanelsProvider.notifier).openTalkConv(conv);
    widget.onOpenTalk?.call();
  }

  Future<void> _send(List<AdminQuestion> ready, {bool fromEnd = false}) async {
    setState(() => _sending = true);
    var failed = false;
    for (final q in ready) {
      final a = _answerOf(q);
      if (a == null) continue;
      final f = await ref
          .read(adminPanelsProvider.notifier)
          .answerQuestion(q.id, a);
      if (!mounted) return;
      if (f != null) {
        showSisNotice(
          context,
          AppLocalizations.of(context).adminSendFailed,
          isError: true,
        );
        failed = true;
        break;
      } else {
        _sel.remove(q.id);
        _saved.remove(q.id);
        _controller(q.id).clear();
        unawaited(_drafts.remove(adminQuestionDraftKey(q.id)));
      }
    }
    if (mounted) {
      setState(() => _sending = false);
      if (mounted && !failed && _page != null) {
        _afterPageSend({for (final q in ready) q.id}, fromEnd: fromEnd);
      }
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/panel_look.dart';
import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../app/floating_bar.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_models.dart';
import '../domain/admin_question_draft.dart';
import '../domain/admin_question_groups.dart';
import '../domain/admin_write_option.dart';
import 'admin_end_summary.dart';
import 'admin_question_group_header.dart';
import 'admin_question_page.dart';
import 'admin_question_filters.dart';
import 'admin_conversation_page.dart';
import 'admin_question_row.dart';
import 'admin_questions_pager.dart';
import 'admin_send_button.dart';
import 'admin_answer_status.dart';
import 'admin_kept_pages.dart';

class AdminQuestionsView extends ConsumerStatefulWidget {
  const AdminQuestionsView({
    super.key,
    this.onOpenTalk,
    this.onQuestionPage,
    this.onlyQuestionId,
    this.onShown,
    this.kept,
  });

  /// Told the number on screen in the question pages, null on the last page.
  final ValueChanged<String?>? onShown;

  /// What stays open while another panel is shown; null = nothing is kept.
  final AdminKeptPages? kept;

  /// Set when this view is a pushed page for one question (an id link in Talk): it opens that question's page at once and closing the page pops the route.
  final String? onlyQuestionId;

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
  int _drops = 0; // counts dropped snapshots: an older draft load is ignored
  final Set<String> _saved = {}; // written answers saved with Save
  // The question (fingerprint) the choice and text in memory belong to.
  final Map<String, String> _for = {};
  final _talking = <String>{};
  List<AdminQuestion> _pageable = const [];
  List<AdminQuestion> _pageList = const [];
  // The questions the open pages started with: the last page counts these.
  List<String> _round = const [];
  int? _page;
  int _pagerGen = 0; // new value = the pager restarts on _page
  bool _onlyTried = false; // onlyQuestionId was looked up once
  String? _draftId; // the first question shown with an answer not sent yet
  final _draftKey = GlobalKey();
  late final AdminKeptPages _kept = widget.kept ?? AdminKeptPages();
  AdminQuestionGroup? get _filter => _kept.group; // null = All
  set _filter(AdminQuestionGroup? group) => _kept.group = group;
  bool get _filterChosen =>
      _kept.groupChosen; // chosen once, never switched alone
  set _filterChosen(bool chosen) => _kept.groupChosen = chosen;
  bool _covered = false; // a page above covered this one last time

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !(ModalRoute.of(context)?.isCurrent ?? true);
    // A page above may have changed a draft: forget it here, so the next build
    // loads it again.
    if (_covered && !covered) _forgetDrafts();
    _covered = covered;
  }

  TextEditingController _controller(String id) =>
      _ctl.putIfAbsent(id, TextEditingController.new);

  void _restore(AdminQuestion q) {
    if (!_restored.add(q.id)) return;
    unawaited(_load(q));
  }

  Future<void> _load(AdminQuestion q) async {
    final drops = _drops;
    final fp = adminQuestionFingerprint(q);
    final t = await _drafts.read(adminQuestionDraftKey(q.id));
    final choice = AdminQuestionChoice.tryParse(
      await _drafts.read(adminChoiceDraftKey(q.id)),
    );
    if (!mounted || drops != _drops) return;
    if (choice != null && choice.fingerprint != fp) {
      unawaited(_drafts.removeQuestion(q.id));
      return;
    }
    if (t.isEmpty && choice == null) return;
    // The owner already touched it.
    if (_for.containsKey(q.id)) return;
    final c = _controller(q.id);
    if (c.text.isEmpty) c.text = t;
    final sel = choice?.sel;
    if (sel != null) {
      _sel.putIfAbsent(q.id, () => sel);
    } else if (t.isNotEmpty && q.kind != 'action' && q.kind != 'text') {
      _sel.putIfAbsent(q.id, () => q.answers.length);
    }
    if (choice?.saved ?? false) _saved.add(q.id);
    _for[q.id] = fp;
    // Text of the released app: from now on it belongs to this question.
    if (choice == null) _persist(q);
    setState(() {});
  }

  /// Stores what the owner just chose or saved, tied to [q] as shown.
  void _persist(AdminQuestion q) {
    final fp = adminQuestionFingerprint(q);
    _for[q.id] = fp;
    final sel = q.kind == 'text' ? null : _sel[q.id];
    final saved = _saved.contains(q.id);
    final empty =
        sel == null && !saved && _controller(q.id).text.trim().isEmpty;
    unawaited(
      _drafts.writeChoice(
        q.id,
        empty
            ? null
            : AdminQuestionChoice(
                fingerprint: fp,
                sel: sel,
                saved: saved,
              ).encode(),
      ),
    );
  }

  /// Drops from memory what was made for a question that changed or is gone.
  void _dropStale(List<AdminQuestion> list) {
    final now = {for (final q in list) q.id: adminQuestionFingerprint(q)};
    for (final id in _restored.toList()) {
      if (_for.containsKey(id) && _for[id] != now[id]) {
        _for.remove(id);
        _sel.remove(id);
        _saved.remove(id);
        _ctl[id]?.clear();
      }
      if (!now.containsKey(id)) _restored.remove(id);
    }
  }

  String? _answerOf(AdminQuestion q) {
    final made = _for[q.id];
    if (made != null && made != adminQuestionFingerprint(q)) return null;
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

  void _forgetDrafts() {
    _drops++;
    _restored.clear();
    _sel.clear();
    _saved.clear();
    _for.clear();
    for (final c in _ctl.values) {
      c.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);
    // The snapshot was dropped (new link, wipe, lock): nothing typed or chosen
    // stays in memory; saved drafts load again.
    ref.listen(adminPanelsProvider.select((s) => s.hasSnapshot), (was, now) {
      if (was != true || now) return;
      _forgetDrafts();
      _filterChosen = false;
    });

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

    _dropStale(list);
    if (_page != null) {
      // The open pages show the questions as they are now.
      final live = {for (final q in list) q.id: q};
      _pageList = [for (final q in _pageList) live[q.id] ?? q];
    }

    if (list.isEmpty && _page == null) {
      return Center(child: Text(l.adminQuestionsEmpty));
    }

    for (final q in list) {
      _restore(q);
    }

    bool isOpen(AdminQuestion q) =>
        !q.waiting && !s.sentQuestions.contains(q.id);
    if (!_filterChosen && list.isNotEmpty) {
      _filterChosen = true;
      _filter = adminOpeningGroup(list.where(isOpen));
    }
    // A page opened for one question number is never filtered.
    final shown = widget.onlyQuestionId != null || _filter == null
        ? list
        : list.where((q) => q.group == _filter).toList();

    _pageable = [
      for (final (_, sub) in adminQuestionCards(shown))
        for (final q in sub.questions)
          if (isOpen(q)) q,
    ];

    final only = widget.onlyQuestionId;
    if (only != null && !_onlyTried) {
      _onlyTried = true;
      final i = _pageable.indexWhere((x) => x.id == only);
      if (i >= 0) {
        _pageList = List.of(_pageable);
        _round = [for (final q in _pageList) q.id];
        _page = i;
      } else {
        // The question is gone (answered meanwhile): nothing to show.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop();
        });
      }
    }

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
          sendBuilder: (context, cur) => _sendFor(
            _pageList.where((x) => x.topic == cur.topic && x.sub == cur.sub),
            s,
            needAll: false,
          ),
          onBack: _closePage,
          onShown: widget.onShown,
          endBuilder: (context) => _endList(s),
          pageBuilder: (context, q, advance) => AdminQuestionPage(
            question: q,
            selected: _sel[q.id] ?? -1,
            saved: _saved.contains(q.id),
            controller: _controller(q.id),
            sent: s.latestAnswer('question', id: q.id),
            onSelected: (i) => setState(() {
              _sel[q.id] = i;
              // Tapping Other again reopens the saved text for editing.
              if (i == q.answers.length || q.kind == 'text') {
                _saved.remove(q.id);
              }
              _persist(q);
            }),
            onTextChanged: () {
              _saved.remove(q.id);
              _persist(q);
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
            onSave: () => setState(() {
              _saved.add(q.id);
              _persist(q);
            }),
            onTalk: _managerQuestion.hasMatch(q.id) ? () => _talk(q.id) : null,
            convTitle: _convTitle(s, q.conv),
            onOpenConv: _convTitle(s, q.conv) == null
                ? null
                // The navigator's context: this page can be removed while the
                // chat stays open.
                : () => unawaited(
                    pushAdminConversation(
                      Navigator.of(context).context,
                      q.conv!,
                      anchorId: q.id,
                    ),
                  ),
          ),
        ),
      );
    }

    final counts = {
      for (final g in AdminQuestionGroup.values)
        g: list.where((q) => q.group == g && isOpen(q)).length,
    };
    // Chosen answers not sent yet, per group.
    final drafts = {
      for (final g in AdminQuestionGroup.values)
        g: list
            .where((q) => q.group == g && isOpen(q) && _answerOf(q) != null)
            .length,
    };
    _draftId = _pageable.where((q) => _answerOf(q) != null).firstOrNull?.id;
    final emptyText = switch (_filter) {
      AdminQuestionGroup.urgent => l.adminQuestionsUrgentEmpty,
      AdminQuestionGroup.job => l.adminQuestionsJobEmpty,
      AdminQuestionGroup.noRush => l.adminQuestionsNoRushEmpty,
      null => l.adminQuestionsEmpty,
    };
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: AdminQuestionFilters(
            selected: _filter,
            counts: counts,
            drafts: drafts,
            onSelected: (g) {
              setState(() => _filter = g);
              _showDraft();
            },
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(emptyText, textAlign: TextAlign.center))
              : SingleChildScrollView(
                  key: const PageStorageKey('admin-questions-list'),
                  padding: sisUnderBar(
                    context,
                    const EdgeInsets.fromLTRB(16, panelCardGap, 16, 16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!shown.any(isOpen))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Center(
                            child: Text(emptyText, textAlign: TextAlign.center),
                          ),
                        ),
                      ..._groups(shown, s),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  /// Brings the first answer not sent yet into view; does nothing when it is.
  void _showDraft() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _draftKey.currentContext;
    if (c == null) return;
    final box = c.findRenderObject()!;
    final b = box.paintBounds;
    // The page's lowest part lies behind the floating bar.
    final under = MediaQuery.paddingOf(c).bottom;
    box.showOnScreen(
      rect: Rect.fromLTRB(b.left, b.top, b.right, b.bottom + under),
    );
  });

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
    for (final (name, sub) in adminQuestionCards(list)) {
      final gKey = adminSubKey(name, sub.name);
      final sendKey = sub.name.isEmpty
          ? ValueKey('admin-send-topic-$name')
          : ValueKey('admin-send-sub-$gKey');
      final open = sub.questions
          .where((q) => !q.waiting && !s.sentQuestions.contains(q.id))
          .toList();
      final unanswered = open.where((q) => _answerOf(q) == null).length;
      final children = <Widget>[
        AdminQuestionGroupHeader(
          key: ValueKey('admin-question-group-$gKey'),
          title: sub.name.isEmpty ? cap(name) : '${cap(name)} · ${sub.name}',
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
      final into = open.isEmpty ? done : out;
      // The first group is raised, the others lie flat.
      final raised = into == out && out.isEmpty;
      final dark = Theme.of(context).brightness == Brightness.dark;
      into.add(
        Container(
          margin: const EdgeInsets.only(bottom: panelCardGap),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: raised ? (dark ? t.surfaceHigh : t.surface) : t.background,
            border: Border.all(color: t.line),
            borderRadius: BorderRadius.circular(SisSizes.radiusCard),
            boxShadow: raised ? panelShadow(context) : null,
          ),
          child: PanelGroup(
            raised: raised,
            bold: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      );
    }
    return [...out, ...done];
  }

  /// The last page: what the computer got and what is still to do; each topic
  /// group with unsent answers has its own Send (owner Q-M-00540).
  Widget _endList(AdminPanelsState s) {
    final live = {for (final q in s.snapshot.questions) q.id: q};
    final round = <AdminQuestion>[];
    var ready = 0, sending = 0, sent = 0, open = 0;
    for (final id in _round) {
      final q = live[id];
      if (q != null) round.add(q);
      if (s.latestAnswer('question', id: id)?.status ==
              AdminAnswerStatus.sent ||
          (q?.waiting ?? false)) {
        sent++;
      } else if (s.sentQuestions.contains(id)) {
        sending++;
      } else if (q != null) {
        _answerOf(q) != null ? ready++ : open++;
      }
    }
    return AdminEndSummary(
      ready: ready,
      sending: sending,
      sent: sent,
      open: open,
      sendList: _unsentGroups(round, s),
    );
  }

  Widget _unsentGroups(List<AdminQuestion> round, AdminPanelsState s) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    String cap(String x) => x.isEmpty ? x : x[0].toUpperCase() + x.substring(1);
    final rows = <Widget>[];
    for (final (name, sub) in adminQuestionCards(round)) {
      final open = sub.questions.where(
        (q) => !q.waiting && !s.sentQuestions.contains(q.id),
      );
      if (!open.any((q) => _answerOf(q) != null)) continue;
      final gKey = adminSubKey(name, sub.name);
      rows.addAll([
        Text(
          sub.name.isEmpty ? cap(name) : '${cap(name)} · ${sub.name}',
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
      KeyedSubtree(
        key: q.id == _draftId ? _draftKey : null,
        child: AdminQuestionRow(
          key: ValueKey('admin-question-${q.id}'),
          question: q,
          waiting: !sending && (q.waiting || s.sentQuestions.contains(q.id)),
          answerText: (q.waiting || s.sentQuestions.contains(q.id))
              ? null
              : _answerOf(q),
          onTap: () => _openPage(q),
          onOpenConv: q.conv == null ? null : () => _openConv(q.conv!),
          refused: a?.status == AdminAnswerStatus.notSent,
        ),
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
      _round = [for (final q in _pageList) q.id];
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
    // Sent from the last page: stay there, whatever is left.
    if (fromEnd) {
      setState(() {
        _pageList = [
          for (final q in old)
            if (!sent.contains(q.id)) q,
        ];
        _page = _pageList.length;
        _pagerGen++;
      });
      return;
    }
    if (sent.isEmpty) return;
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

  /// The topic (name) of conversation [conv] when it is on the phone, else null.
  String? _convTitle(AdminPanelsState s, String? conv) => conv == null
      ? null
      : s.snapshot.conversations.where((c) => c.id == conv).firstOrNull?.topic;

  void _closePage() {
    if (widget.onlyQuestionId != null) {
      // This page's own route: another page may lie over it by now.
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        Navigator.of(context).pop();
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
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
    // A page opened by a number may have no Talk tab under it: open the new chat
    // itself, and take the request so a tab below does not open it a second time.
    if (widget.onlyQuestionId != null) {
      final conv = ref.read(adminPanelsProvider).talkOpenConv;
      if (conv != null) {
        ref.read(adminPanelsProvider.notifier).clearTalkOpen();
        unawaited(
          pushAdminConversation(
            Navigator.of(context).context,
            conv,
            anchorId: id,
          ),
        );
      }
    }
    _closePage();
    widget.onOpenTalk?.call();
  }

  void _openConv(String conv) {
    ref.read(adminPanelsProvider.notifier).openTalkConv(conv);
    widget.onOpenTalk?.call();
  }

  Future<void> _send(List<AdminQuestion> ready, {bool fromEnd = false}) async {
    // The answers as they are at the tap: nothing picked or typed afterwards, on
    // any page, goes out with this Send.
    final tapped = [for (final q in ready) (q, _answerOf(q))];
    setState(() => _sending = true);
    var failed = false;
    final done = <String>{};
    for (final (q, a) in tapped) {
      // Only for the exact question and option the owner saw.
      final now = ref
          .read(adminPanelsProvider)
          .snapshot
          .questions
          .where((x) => x.id == q.id)
          .firstOrNull;
      if (now == null ||
          adminQuestionFingerprint(now) != adminQuestionFingerprint(q)) {
        continue;
      }
      // A page above may have sent it already.
      if (ref.read(adminPanelsProvider).sentQuestions.contains(q.id)) continue;
      if (a == null) continue;
      final f = adminUnshown(
        await ref.read(adminPanelsProvider.notifier).answerQuestion(q.id, a),
      );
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
        done.add(q.id);
      }
    }
    if (mounted) {
      setState(() => _sending = false);
      if (mounted && !failed && _page != null) {
        _afterPageSend(done, fromEnd: fromEnd);
      }
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_models.dart';
import 'admin_conversation_page.dart';
import 'admin_english.dart';
import 'admin_question_page.dart';

/// Pushes a full page that shows the decided admin question with the given [id].
Future<void> pushAdminDecided(BuildContext context, String id) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => adminEnglish(
        context,
        Scaffold(
          backgroundColor: SisBrand.of(context).background,
          body: SafeArea(child: AdminDecidedPage(id: id)),
        ),
      ),
    ),
  );
}

/// Shows an answered or decided question, read only.
class AdminDecidedPage extends ConsumerWidget {
  const AdminDecidedPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(adminPanelsProvider);
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);

    final q = s.snapshot.questions.where((x) => x.id == id).firstOrNull;
    final sent = s.sentQuestions.contains(id);
    final AdminDecided? d;
    if (q != null && (q.waiting || sent)) {
      final sentAnswer = sent
          ? s.latestAnswer('question', id: id)?.message['answer']
          : null;
      d = AdminDecided(
        id: id,
        text: q.text,
        answer: sentAnswer is String ? sentAnswer : q.answer,
        closed: false,
        conv: q.conv,
      );
    } else {
      d = s.snapshot.decided.where((x) => x.id == id).firstOrNull;
    }
    final conv = d?.conv;
    final title = conv == null
        ? null
        : s.snapshot.conversations
              .where((c) => c.id == conv)
              .firstOrNull
              ?.topic;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
          child: IconButton(
            key: const ValueKey('admin-questions-back'),
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        if (d != null)
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AdminQuestionHead(id: d.id, text: d.text),
                  if (conv != null)
                    AdminQuestionTalkLine(
                      id: d.id,
                      conv: conv,
                      convTitle: title,
                      onOpenConv: title == null
                          ? null
                          : () => unawaited(
                              pushAdminConversation(
                                context,
                                conv,
                                anchorId: id,
                              ),
                            ),
                    ),
                  const SizedBox(height: 16),
                  if (d.closed)
                    Text(
                      l.adminQuestionClosedNoAnswer,
                      key: const ValueKey('admin-decided-closed'),
                      style: TextStyle(color: t.muted),
                    )
                  else if (d.answer.isEmpty)
                    Text(l.adminWaiting, style: TextStyle(color: t.muted))
                  else
                    Container(
                      key: const ValueKey('admin-decided-answer'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: t.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.adminQuestionYourAnswer,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Text(d.answer),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

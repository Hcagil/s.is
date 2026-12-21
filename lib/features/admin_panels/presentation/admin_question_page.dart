import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';
import 'admin_answer_area.dart';

class AdminQuestionPage extends StatelessWidget {
  const AdminQuestionPage({
    super.key,
    required this.question,
    required this.selected,
    required this.saved,
    required this.controller,
    required this.onSelected,
    required this.onTextChanged,
    required this.onAdvance,
    required this.onSave,
    this.onTalk,
    this.onOpenConv,
    this.convTitle,
  });

  final AdminQuestion question;
  final int selected;
  final bool saved;
  final TextEditingController controller;
  final ValueChanged<int> onSelected;
  final VoidCallback onTextChanged;
  final VoidCallback onAdvance;
  final VoidCallback onSave;

  /// "Talk in the Box": shown only when set (manager questions).
  final VoidCallback? onTalk;

  /// The title of the conversation the question came from; null when that conversation is not on the phone (the line is then grey and cannot be tapped).
  final String? convTitle;
  final VoidCallback? onOpenConv;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  question.id,
                  style: TextStyle(color: t.muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Theme(
                  data: Theme.of(context).copyWith(
                    textTheme: Theme.of(context).textTheme.copyWith(
                      bodyMedium: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(
                            fontSize: 18,
                            height: 1.5,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  child: SisMarkdown(question.text),
                ),
                if (onTalk != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: ValueKey('admin-question-talk-${question.id}'),
                      onPressed: onTalk,
                      child: Text(l.adminQuestionTalkInBox),
                    ),
                  ),
                if (question.conv != null)
                  InkWell(
                    key: ValueKey('admin-question-conv-${question.id}'),
                    onTap: onOpenConv,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${l.adminTalk}: ${convTitle ?? question.conv}',
                            style: TextStyle(
                              color: onOpenConv != null ? t.brand : t.muted,
                              decoration: onOpenConv != null
                                  ? TextDecoration.underline
                                  : null,
                            ),
                          ),
                          if (onOpenConv != null)
                            Icon(Icons.chevron_right, size: 18, color: t.brand),
                        ],
                      ),
                    ),
                  ),
                if (question.ctx.isNotEmpty)
                  Container(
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
                          l.adminQuestionWhy,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        SisMarkdown(question.ctx, color: t.muted),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                AdminAnswerOptions(
                  question: question,
                  selected: selected,
                  controller: controller,
                  onSelected: onSelected,
                  onTextChanged: onTextChanged,
                  onAdvance: onAdvance,
                  saved: saved,
                ),
              ],
            ),
          ),
        ),
        AdminAnswerSave(
          question: question,
          selected: selected,
          controller: controller,
          saved: saved,
          onAdvance: onAdvance,
          onSave: onSave,
        ),
      ],
    );
  }
}

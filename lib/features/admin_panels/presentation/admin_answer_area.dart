import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/controls.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../domain/admin_models.dart';
import '../domain/admin_write_option.dart';

bool adminShowsWriteBox(AdminQuestion q, int selected, bool saved) {
  if (q.kind == 'text') return true;
  if (q.kind == 'action') return false;
  return !saved && selected == q.answers.length;
}

class AdminAnswerOptions extends StatelessWidget {
  const AdminAnswerOptions({
    super.key,
    required this.question,
    required this.selected,
    required this.controller,
    required this.onSelected,
    required this.onTextChanged,
    required this.onAdvance,
    required this.saved,
  });

  final AdminQuestion question;
  final int selected;
  final TextEditingController controller;
  final ValueChanged<int> onSelected;
  final VoidCallback onTextChanged;
  final VoidCallback onAdvance;
  final bool saved;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (question.kind == 'action')
          OutlinedButton(
            key: ValueKey('admin-question-done-${question.id}'),
            onPressed: () {
              onSelected(0);
              onAdvance();
            },
            child: Text(selected == 0 ? '${l.adminDone} ✓' : l.adminDone),
          )
        else if (question.kind == 'text') ...[
          _field(l),
        ] else ...[
          for (int i = 0; i < question.answers.length; i++)
            if (!adminAnswerAsksToWrite(question.answers[i]))
              SisChoiceCard<int>(
                key: ValueKey('admin-question-choice-${question.id}-$i'),
                value: i,
                groupValue: selected,
                onChanged: (v) {
                  onSelected(v);
                  onAdvance();
                },
                title: question.answers[i],
                subtitle: i + 1 == question.recommended
                    ? l.adminRecommended
                    : null,
              ),
          SisChoiceCard<int>(
            key: ValueKey('admin-question-choice-${question.id}-other'),
            value: question.answers.length,
            groupValue: selected,
            onChanged: onSelected,
            title: l.adminOther,
          ),
          if (saved &&
              selected == question.answers.length &&
              controller.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                controller.text.trim(),
                key: ValueKey('admin-question-other-saved-${question.id}'),
                style: TextStyle(color: t.brand),
              ),
            )
          else if (adminShowsWriteBox(question, selected, saved))
            _field(l),
        ],
      ],
    );
  }

  Widget _field(AppLocalizations l) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        key: ValueKey('admin-question-text-${question.id}'),
        controller: controller,
        onChanged: (_) => onTextChanged(),
        inputFormatters: [LengthLimitingTextInputFormatter(adminDraftMax)],
        minLines: 1,
        maxLines: 4,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          hintText: l.adminWriteAnswer,
        ),
      ),
    );
  }
}

class AdminAnswerSave extends StatelessWidget {
  const AdminAnswerSave({
    super.key,
    required this.question,
    required this.selected,
    required this.controller,
    required this.saved,
    required this.onAdvance,
    required this.onSave,
  });

  final AdminQuestion question;
  final int selected;
  final TextEditingController controller;
  final bool saved;
  final VoidCallback onAdvance;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    if (!adminShowsWriteBox(question, selected, saved)) {
      return const SizedBox.shrink();
    }
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    return Container(
      decoration: BoxDecoration(
        color: t.background,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: ValueKey('admin-question-save-${question.id}'),
            onPressed: controller.text.trim().isEmpty
                ? null
                : () {
                    onSave();
                    onAdvance();
                  },
            child: Text(l.adminSave),
          ),
        ),
      ),
    );
  }
}

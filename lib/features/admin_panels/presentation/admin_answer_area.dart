import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/controls.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../domain/admin_models.dart';
import '../domain/admin_write_option.dart';

class AdminAnswerArea extends StatelessWidget {
  const AdminAnswerArea({
    super.key,
    required this.question,
    required this.selected,
    required this.controller,
    required this.onSelected,
    required this.onTextChanged,
    required this.onAdvance,
    required this.onSave,
    this.maxHeight,
  });

  final AdminQuestion question;
  final int selected;
  final TextEditingController controller;
  final ValueChanged<int> onSelected;
  final VoidCallback onTextChanged;
  final VoidCallback onAdvance;

  /// The written answer was saved (Save button).
  final VoidCallback onSave;

  /// Tallest the area may be (the page passes half of its own height, so the
  /// text above keeps room when the keyboard is up); null = half the screen.
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    return Container(
      decoration: BoxDecoration(
        color: t.background,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight ?? MediaQuery.sizeOf(context).height * 0.5,
        ),
        child: SingleChildScrollView(
          child: Column(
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
                _save(l),
              ] else ...[
                for (int i = 0; i < question.answers.length; i++)
                  SisChoiceCard<int>(
                    key: ValueKey('admin-question-choice-${question.id}-$i'),
                    value: i,
                    groupValue: selected,
                    onChanged: (v) {
                      onSelected(v);
                      if (!adminAnswerAsksToWrite(question.answers[v])) {
                        onAdvance();
                      }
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
                if (selected == question.answers.length ||
                    (selected >= 0 &&
                        selected < question.answers.length &&
                        adminAnswerAsksToWrite(
                          question.answers[selected],
                        ))) ...[
                  _field(l),
                  _save(l),
                ],
              ],
            ],
          ),
        ),
      ),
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

  Widget _save(AppLocalizations l) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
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
    );
  }
}

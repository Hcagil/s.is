import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/floating_bar.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';
import 'admin_block.dart';

class AdminCardDetail extends StatelessWidget {
  const AdminCardDetail({super.key, required this.card, required this.onBack});

  final AdminCard card;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('admin-card-back'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: onBack,
            ),
            Expanded(
              child: Text(
                card.id,
                style: theme.textTheme.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: sisUnderBar(context, const EdgeInsets.all(16)),
            children: [
              // SisMarkdown takes its format from bodyMedium.
              Theme(
                data: theme.copyWith(
                  textTheme: theme.textTheme.copyWith(
                    bodyMedium: theme.textTheme.bodyLarge,
                  ),
                ),
                child: SisMarkdown(card.oneLiner, selectable: true),
              ),
              const SizedBox(height: 4),
              _typeStateLine(context, card, l),
              if (card.applies != null)
                _field(l.adminCardApplies, card.applies!),
              if (card.area != null) _field(l.adminCardArea, card.area!),
              if (card.when.isNotEmpty)
                _field(l.adminCardWhen, card.when.join(', ')),
              if (card.words.isNotEmpty)
                _field(l.adminCardWords, card.words.join('\n')),
              if (card.allows != null) _field(l.adminCardAllows, card.allows!),
              if (card.forbids != null)
                _field(l.adminCardForbids, card.forbids!),
            ],
          ),
        ),
      ],
    );
  }
}

Widget _typeStateLine(
  BuildContext context,
  AdminCard card,
  AppLocalizations l,
) {
  final typeLabel = card.type == 'app' ? l.adminCardsApp : l.adminCardsRule;
  final stateLabel = card.state == 'proposed'
      ? l.adminCardsProposed
      : l.adminCardsActive;
  return SelectableText(
    '$typeLabel - $stateLabel',
    style: Theme.of(context).textTheme.bodySmall,
  );
}

Widget _field(String label, String body) {
  return Padding(
    padding: const EdgeInsets.only(top: 16),
    child: AdminBlock(
      heading: label,
      child: SisMarkdown(body, selectable: true),
    ),
  );
}

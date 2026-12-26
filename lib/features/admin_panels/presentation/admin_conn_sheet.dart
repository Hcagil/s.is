import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_panels_repository.dart';
import 'admin_english.dart';
import 'admin_talk_time.dart';

/// The small sheet after a tap on the icon when the direct way still doesn't work.
Future<void> showAdminConnSheet(BuildContext context, AdminDirectMiss miss) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => adminEnglish(
      context,
      Builder(
        builder: (ctx) {
          final l = AppLocalizations.of(ctx);
          final text = Theme.of(ctx).textTheme;
          final why = switch (miss.why) {
            AdminDirectWhy.noKey => l.adminConnWhyNoKey,
            AdminDirectWhy.resting => l.adminConnWhyResting,
            AdminDirectWhy.name => l.adminConnWhyName,
            AdminDirectWhy.noAnswer => l.adminConnWhyNoAnswer,
            AdminDirectWhy.refused => l.adminConnWhyRefused,
          };
          final at = adminQuestionTime(
            l,
            miss.at.millisecondsSinceEpoch ~/ 1000,
            DateTime.now(),
          );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.adminConnNoDirect, style: text.titleMedium),
                  const SizedBox(height: 8),
                  Text(why, style: text.bodyMedium),
                  // Without a key nothing was tried, so there is no time to show.
                  if (miss.why != AdminDirectWhy.noKey && at != null) ...[
                    const SizedBox(height: 8),
                    Text(l.adminConnLastTry(at), style: text.bodySmall),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

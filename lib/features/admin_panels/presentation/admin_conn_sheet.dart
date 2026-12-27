import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_panels_repository.dart';
import 'admin_conn_icon.dart';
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
          final last = miss.lastTry;
          final reason = switch (last?.step) {
            null => null,
            AdminTryStep.noKey => l.adminConnTryNoKey,
            AdminTryStep.expired => l.adminConnTryExpired,
            AdminTryStep.name => l.adminConnTryName,
            AdminTryStep.connect ||
            AdminTryStep.timeout => l.adminConnTryNoAnswer,
            AdminTryStep.tls => l.adminConnTrySecurity,
            AdminTryStep.refused => l.adminConnTryRefused,
          };
          final at = last == null
              ? null
              : adminQuestionTime(
                  l,
                  last.at.millisecondsSinceEpoch ~/ 1000,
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
                  if (reason != null && at != null) ...[
                    const SizedBox(height: 8),
                    Text(l.adminConnLastTry(reason, at), style: text.bodySmall),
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

/// The connection icon of a top row; a tap tries the direct way again.
class AdminConnAction extends ConsumerWidget {
  const AdminConnAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(adminPanelsProvider.select((s) => s.conn));
    return AdminConnIcon(conn, () async {
      final n = ref.read(adminPanelsProvider.notifier);
      await n.reconnect();
      final miss = n.directMiss;
      if (miss != null && context.mounted) {
        await showAdminConnSheet(context, miss);
      }
    });
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';
import '../application/update_controller.dart';

/// Blocking screen shown only when the build is below the supported minimum.
class UpdateRequiredScreen extends ConsumerWidget {
  const UpdateRequiredScreen({
    super.key,
    required this.installed,
    required this.minimum,
  });

  final int installed;
  final int minimum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.system_update, size: 48),
                const SizedBox(height: 16),
                Text(
                  AppLocalizations.of(context).updateRequiredTitle,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  AppLocalizations.of(context).updateRequiredBody,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () async {
                    final l10n = AppLocalizations.of(context);
                    final opened = await ref
                        .read(updateControllerProvider.notifier)
                        .updateNow();
                    if (!opened && context.mounted) {
                      showSisNotice(
                        context,
                        defaultTargetPlatform == TargetPlatform.iOS
                            ? l10n.updateTestFlightOpenFailed
                            : l10n.updatePlayOpenFailed,
                        isError: true,
                      );
                    }
                  },
                  child: Text(AppLocalizations.of(context).updateNow),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

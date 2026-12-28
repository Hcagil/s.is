import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import 'admin_english.dart';

/// What the owner picked in the file menu.
enum AdminFileChoice {
  /// Share the file.
  share,

  /// Save the file to Downloads.
  save,
}

/// Shows the menu; null when closed by tapping outside or Back.
Future<AdminFileChoice?> showAdminFileMenu(BuildContext context) {
  return showModalBottomSheet<AdminFileChoice>(
    context: context,
    builder: (_) => adminEnglish(
      context,
      Builder(
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const ValueKey('admin-file-menu-share'),
                leading: const Icon(Icons.share_rounded),
                title: Text(AppLocalizations.of(ctx).adminShare),
                onTap: () => Navigator.of(ctx).pop(AdminFileChoice.share),
              ),
              ListTile(
                key: const ValueKey('admin-file-menu-save'),
                leading: const Icon(Icons.download_rounded),
                title: Text(
                  AppLocalizations.of(ctx).adminTalkFileSaveToDownloads,
                ),
                onTap: () => Navigator.of(ctx).pop(AdminFileChoice.save),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import 'admin_english.dart';

/// Opens the viewer full screen over the current screen.
Future<void> showAdminTextViewer(
  BuildContext context, {
  required String name,
  required String text,
  required bool markdown,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => adminEnglish(
        context,
        AdminTextViewer(name: name, text: text, markdown: markdown),
      ),
    ),
  );
}

/// Full-screen viewer for a received text file.
class AdminTextViewer extends StatelessWidget {
  const AdminTextViewer({
    super.key,
    required this.name,
    required this.text,
    required this.markdown,
  });

  final String name;
  final String text;
  final bool markdown;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: SisBrand.of(context).background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          key: const ValueKey('admin-text-viewer-back'),
          tooltip: l.adminTalkFileViewerBack,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          name,
          key: const ValueKey('admin-text-viewer-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('admin-text-viewer-body'),
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: markdown
                ? SisMarkdown(text, selectable: true)
                : SelectableText(
                    text,
                    style: TextStyle(color: SisBrand.of(context).text),
                  ),
          ),
        ),
      ),
    );
  }
}

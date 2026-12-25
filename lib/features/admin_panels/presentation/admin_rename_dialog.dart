import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';

/// The error text for [name] (the raw field text), or null when it is fine to send. Rules: trimmed empty -> failNameEmpty; over 80 characters (Dart runes) -> failNameTooLong(80); a line break or control character (Unicode Cc, Zl, Zp) inside the trimmed text -> adminTalkRenameOneLine.
String? adminRenameError(AppLocalizations l, String name) {
  final t = name.trim();
  if (t.isEmpty) return l.failNameEmpty;
  if (t.runes.length > 80) return l.failNameTooLong(80);
  if (RegExp(r'[\p{Cc}\p{Zl}\p{Zp}]', unicode: true).hasMatch(t)) {
    return l.adminTalkRenameOneLine;
  }
  return null;
}

/// Asks for the new name of a Talk conversation. Returns the trimmed name, or null when cancelled.
Future<String?> showAdminRenameDialog(
  BuildContext context, {
  required String initial,
}) => showDialog<String>(
  context: context,
  builder: (_) => Localizations.override(
    context: context,
    locale: const Locale('en'),
    child: _AdminRenameDialog(initial: initial),
  ),
);

class _AdminRenameDialog extends StatefulWidget {
  const _AdminRenameDialog({required this.initial});

  final String initial;

  @override
  State<_AdminRenameDialog> createState() => _AdminRenameDialogState();
}

class _AdminRenameDialogState extends State<_AdminRenameDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final l = AppLocalizations.of(context);
    final text = _controller.text.trim();
    final error = adminRenameError(l, text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      key: const ValueKey('admin-rename-dialog'),
      title: Text(l.adminTalkRenameTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('admin-rename-field'),
            controller: _controller,
            autofocus: true,
            maxLines: 1,
            decoration: InputDecoration(
              hintText: l.adminTalkRenameHint,
              hintMaxLines: 2,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null)
            Text(
              _error!,
              key: const ValueKey('admin-rename-error'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: SisBrand.of(context).danger),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('admin-rename-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.adminCardCancel),
        ),
        TextButton(
          key: const ValueKey('admin-rename-save'),
          onPressed: _submit,
          child: Text(l.commonSave),
        ),
      ],
    );
  }
}

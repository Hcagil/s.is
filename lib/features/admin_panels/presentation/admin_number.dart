import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/app_localizations.dart';

/// The number of a question, mock or task, small; a long press offers Copy.
class AdminNumber extends StatelessWidget {
  const AdminNumber(this.number, {super.key});
  final String number;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (d) => _menu(context, d.globalPosition),
      // A long press needs a full-size target.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: Text(number, style: Theme.of(context).textTheme.bodySmall),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final box = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final messenger = ScaffoldMessenger.of(context);
    final l = AppLocalizations.of(context);
    final picked = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & box.size),
      items: [PopupMenuItem(value: true, child: Text(l.adminCopy))],
    );
    if (picked == true) {
      await Clipboard.setData(ClipboardData(text: number));
      messenger.showSnackBar(SnackBar(content: Text(l.adminCopied)));
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

class AdminQuestionsPager extends StatefulWidget {
  const AdminQuestionsPager({
    super.key,
    required this.questions,
    required this.initialPage,
    required this.sendCount,
    required this.sending,
    required this.onSend,
    required this.onBack,
    required this.pageBuilder,
  });

  final List<AdminQuestion> questions;
  final int initialPage;
  final int sendCount;
  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onBack;
  final Widget Function(
    BuildContext context,
    AdminQuestion q,
    VoidCallback advance,
  )
  pageBuilder;

  @override
  State<AdminQuestionsPager> createState() => _AdminQuestionsPagerState();
}

class _AdminQuestionsPagerState extends State<AdminQuestionsPager> {
  late final PageController _pc = PageController(
    initialPage: widget.initialPage,
  );
  late int _page = widget.initialPage;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _advance() {
    final from = _page;
    FocusManager.instance.primaryFocus?.unfocus();
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (!mounted || _page != from || !_pc.hasClients) return;
      unawaited(
        _pc.nextPage(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final count = widget.questions.length;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('admin-questions-back'),
                  icon: const Icon(Icons.arrow_back),
                  onPressed: widget.onBack,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      _page < count
                          ? l.adminQuestionPosition(_page + 1, count)
                          : l.adminAllAnswered,
                      key: const ValueKey('admin-questions-position'),
                      style: text.titleMedium,
                    ),
                  ),
                ),
                FilledButton(
                  key: const ValueKey('admin-send'),
                  onPressed: widget.sendCount == 0 || widget.sending
                      ? null
                      : widget.onSend,
                  child: Text(l.adminSend(widget.sendCount)),
                ),
              ],
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pc,
              onPageChanged: (i) => setState(() => _page = i),
              children: [
                for (final q in widget.questions)
                  KeyedSubtree(
                    key: ValueKey('admin-question-page-${q.id}'),
                    child: widget.pageBuilder(context, q, _advance),
                  ),
                _last(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _last(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 56, color: t.brand),
            const SizedBox(height: 16),
            Text(
              l.adminAllAnsweredTitle(widget.questions.length),
              key: const ValueKey('admin-questions-all-title'),
              textAlign: TextAlign.center,
              style: text.titleLarge,
            ),
            const SizedBox(height: 12),
            Text(
              l.adminAllAnsweredText(widget.sendCount),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              l.adminAllAnsweredHint,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted),
            ),
          ],
        ),
      ),
    );
  }
}

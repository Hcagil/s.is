import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

class AdminQuestionsPager extends StatefulWidget {
  const AdminQuestionsPager({
    super.key,
    required this.questions,
    required this.initialPage,
    required this.sendBuilder,
    required this.onBack,
    required this.endBuilder,
    required this.pageBuilder,
    this.onShown,
  });

  /// Told the number now on screen, null on the last page.
  final ValueChanged<String?>? onShown;

  final List<AdminQuestion> questions;
  final int initialPage;

  /// The top-right Send button of the group of the question on screen.
  final Widget Function(BuildContext context, AdminQuestion current)
  sendBuilder;
  final VoidCallback onBack;

  /// The content of the last page.
  final WidgetBuilder endBuilder;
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

  void _tellShown() => widget.onShown?.call(
    _page < widget.questions.length ? widget.questions[_page].id : null,
  );

  @override
  void initState() {
    super.initState();
    _tellShown();
  }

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
                          : '',
                      key: const ValueKey('admin-questions-position'),
                      style: text.titleMedium,
                    ),
                  ),
                ),
                if (_page < count)
                  KeyedSubtree(
                    key: const ValueKey('admin-send'),
                    child: widget.sendBuilder(context, widget.questions[_page]),
                  )
                else
                  const SizedBox(width: 48),
              ],
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pc,
              onPageChanged: (i) {
                setState(() => _page = i);
                _tellShown();
              },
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
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: SingleChildScrollView(child: widget.endBuilder(context)),
      ),
    );
  }
}

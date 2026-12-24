import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/admin_panels_controller.dart';
import 'admin_decided_page.dart';
import 'admin_english.dart';
import 'admin_questions_view.dart';
import 'admin_undo_bar.dart';

/// Pushes the page of the question number [id].
Future<void> pushAdminNumber(BuildContext context, String id) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => adminEnglish(context, AdminNumberPage(id: id)),
      ),
    );

class AdminNumberPage extends ConsumerStatefulWidget {
  const AdminNumberPage({super.key, required this.id});

  final String id;

  @override
  ConsumerState<AdminNumberPage> createState() => _AdminNumberPageState();
}

class _AdminNumberPageState extends ConsumerState<AdminNumberPage> {
  // The number on screen in the answerable body.
  late String? _shown = widget.id;
  // Which body was built last.
  bool _answerable = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final shown = _shown;
    if (shown != null) {
      _answerable = !s.opensReadOnly(shown, wasAnswerable: _answerable);
    }
    return Scaffold(
      backgroundColor: SisBrand.of(context).background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _answerable
                  ? AdminQuestionsView(
                      onlyQuestionId: shown ?? widget.id,
                      onShown: (v) => _shown = v,
                    )
                  : AdminDecidedPage(id: shown ?? widget.id),
            ),
            const AdminUndoBar(safeBottom: false),
          ],
        ),
      ),
    );
  }
}

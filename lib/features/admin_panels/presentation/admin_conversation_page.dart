import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/admin_panels_controller.dart';
import 'admin_conversation_view.dart';
import 'admin_english.dart';
import 'admin_undo_bar.dart';

/// Opens a conversation as its own pushed page, so the system Back
/// button returns to the screen it was opened from.
Future<void> pushAdminConversation(
  BuildContext context,
  String conv, {
  String? anchorId,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => adminEnglish(
      context,
      AdminConversationPage(conv: conv, anchorId: anchorId),
    ),
  ),
);

class AdminConversationPage extends ConsumerStatefulWidget {
  const AdminConversationPage({super.key, required this.conv, this.anchorId});

  final String conv;
  final String? anchorId;

  @override
  ConsumerState<AdminConversationPage> createState() =>
      _AdminConversationPageState();
}

class _AdminConversationPageState extends ConsumerState<AdminConversationPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref.read(adminPanelsProvider.notifier).requestHistory(widget.conv),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(adminPanelsProvider);
    final c = s.snapshot.conversations
        .where((c) => c.id == widget.conv)
        .firstOrNull;
    return Scaffold(
      backgroundColor: SisBrand.of(context).background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: AdminConversationView(
                conv: widget.conv,
                topic: c?.topic ?? '',
                anchorId: widget.anchorId,
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
            const AdminUndoBar(safeBottom: false),
          ],
        ),
      ),
    );
  }
}

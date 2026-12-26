import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/admin_panels_controller.dart';
import 'admin_conversation_view.dart';
import 'admin_english.dart';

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
    // A chat not yet on the phone: ask for its older lines once it is known.
    ref.listen(
      adminPanelsProvider.select(
        (s) => s.snapshot.conversations.any((c) => c.id == widget.conv),
      ),
      (_, known) {
        if (known) {
          unawaited(
            ref.read(adminPanelsProvider.notifier).requestHistory(widget.conv),
          );
        }
      },
    );
    final c = s.snapshot.conversations
        .where((c) => c.id == widget.conv)
        .firstOrNull;
    // Until the chat is on the phone: the question it was opened for.
    final asked = s.snapshot.questions
        .where((q) => q.id == widget.anchorId)
        .firstOrNull
        ?.text;
    return Scaffold(
      backgroundColor: SisBrand.of(context).background,
      body: SafeArea(
        child: AdminConversationView(
          conv: widget.conv,
          topic: c?.topic ?? asked ?? '',
          anchorId: widget.anchorId,
          onBack: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}

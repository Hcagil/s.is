import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_drafts.dart';
import '../application/admin_mock_request.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../domain/admin_marks.dart';
import 'admin_bottom_bar.dart';
import 'admin_cards_view.dart';
import 'admin_dashboard_view.dart';
import 'admin_link_view.dart';
import 'admin_mock_view.dart';
import 'admin_preview_page.dart';
import 'admin_questions_view.dart';
import 'admin_talk_view.dart';
import 'admin_tasks_view.dart';
import 'admin_undo_bar.dart';

/// Opens Admin Panels. Everything inside is English whatever the app language
/// is (owner Q-M-00509); sheets and dialogs opened from inside re-apply it.
Future<void> showAdminPanels(BuildContext context) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (ctx) => Localizations.override(
          context: ctx,
          locale: const Locale('en'),
          child: const AdminPanelsScreen(),
        ),
      ),
    );

class AdminPanelsScreen extends ConsumerStatefulWidget {
  const AdminPanelsScreen({
    super.key,
    this.initialTab = 0,
    this.initialConversation,
  });

  /// Tab to start on (1 = Talk); a tapped admin notification opens Talk.
  final int initialTab;

  /// A Talk conversation to open once the panels are unlocked; the caller has shape-checked it.
  final String? initialConversation;

  @override
  ConsumerState<AdminPanelsScreen> createState() => _AdminPanelsScreenState();
}

class _AdminPanelsScreenState extends ConsumerState<AdminPanelsScreen>
    with WidgetsBindingObserver {
  late int _index = widget.initialTab;
  late String? _pendingConv = widget.initialConversation;
  bool _questionPage = false; // a question page hides the bars
  bool _locked = false;
  late final AdminPanelsController _panels;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _panels = ref.read(adminPanelsProvider.notifier);
    _panels.onLocked = _closeAbove;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final n = ref.read(adminPanelsProvider.notifier);
      n.setForeground(true);
      n.open(AppLocalizations.of(context).adminUnlockReason);
    });
  }

  /// A real lock: every page above the panels screen goes (picker, caption,
  /// video review, big photo, text viewer).
  void _closeAbove() {
    final own = ModalRoute.of(context);
    if (own == null || !own.isActive) return;
    final nav = Navigator.of(context);
    // Removed, not popped: no frames run in the background, so an animation
    // would not end.
    while (!own.isCurrent) {
      Route<dynamic>? top;
      nav.popUntil((r) {
        top = r;
        return true;
      });
      if (top == null || top == own) break;
      nav.removeRoute(top!);
    }
    WidgetsBinding.instance.scheduleForcedFrame();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // The home icon keeps the panels alive: stop the refresh when leaving. A
    // newer screen (a tapped notification) may already own them.
    if (_panels.onLocked == _closeAbove) {
      _panels.onLocked = null;
      _panels.setForeground(false);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final n = ref.read(adminPanelsProvider.notifier);
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      // Background: save unsent text, then lock; the unlock is asked again on return.
      unawaited(ref.read(adminDraftsProvider).flush());
      if (n.lock()) _locked = true;
    } else if (s == AppLifecycleState.resumed) {
      n.setForeground(true);
      final late = n.takeHeldLock(); // locked after the picker hold ended
      if (_locked || late) {
        _locked = false;
        n.open(AppLocalizations.of(context).adminUnlockReason);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final panels = ref.watch(adminPanelsProvider);
    // A tap on a mock message in Talk: open it over the chat, which stays as it is.
    ref.listen(adminMockRequestProvider, (_, id) {
      if (id == null) return;
      ref.read(adminMockRequestProvider.notifier).clear();
      unawaited(showAdminPreview(context, id));
    });
    // A take-back hides the computer's "approved" until the computer drops it.
    ref.listen(
      adminPanelsProvider.select(
        (s) => (
          s.snapshot.dashboard?.mockApproved,
          s.snapshot.dashboard?.mockTakenBack,
        ),
      ),
      (_, lists) {
        final (listed, takenBack) = lists;
        if (listed == null) return;
        unawaited(
          ref
              .read(adminFilesProvider.notifier)
              .settleTakenBack(listed, takenBack ?? const {}),
        );
      },
    );
    final gate = panels.gate;
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);

    if (gate == AdminGate.ready && _pendingConv != null) {
      final conv = _pendingConv!;
      _pendingConv = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(adminPanelsProvider.notifier).openTalkConversation(conv);
        }
      });
    }

    const tabs = [null, 'talk', 'questions', 'tasks', null, null];
    final openTab = tabs[_index];
    final counts = panels.newCounts;
    if (gate == AdminGate.ready &&
        openTab != null &&
        openTab != 'talk' && // talk counts unread conversations, not seen ids
        (counts[openTab] ?? 0) > 0) {
      // The tab that is open shows no number: what it holds is seen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(adminPanelsProvider.notifier).markSeen(openTab);
      });
    }

    final mockCount = adminNewMockCount(
      ref.watch(adminFilesProvider),
      panels.seen,
      approved: panels.snapshot.dashboard?.mockApproved ?? const {},
      shipping: panels.snapshot.dashboard?.mockShipping ?? const {},
    );
    // An open question page dies with its view (a lock, another tab).
    if (gate != AdminGate.ready || _index != 2) _questionPage = false;
    final full = _questionPage;
    return Scaffold(
      backgroundColor: t.background,
      appBar: full
          ? null
          : AppBar(
              title: Text(l.adminTitle),
              actions: [
                if (gate == AdminGate.ready)
                  _ConnIcon(
                    panels.conn,
                    t.muted,
                    () => unawaited(
                      ref.read(adminPanelsProvider.notifier).reconnect(),
                    ),
                  ),
              ],
            ),
      body: SafeArea(
        child: switch (gate) {
          AdminGate.checking => const Align(
            alignment: Alignment.topCenter,
            child: SisProgressLine(),
          ),
          AdminGate.cancelled => _Message(
            text: l.adminUnlockCancelled,
            buttonLabel: l.adminUnlockRetry,
            onPressed: _reopen,
          ),
          AdminGate.noLock => _Message(text: l.adminUnlockNoLock),
          AdminGate.notOwner => const SizedBox.shrink(),
          AdminGate.link => const AdminLinkView(),
          AdminGate.failed => _Message(
            text: l.adminLoadFailed,
            buttonLabel: l.adminRetry,
            onPressed: _reopen,
          ),
          AdminGate.ready => switch (_index) {
            1 => const AdminTalkView(key: ValueKey('admin-panel-0')),
            2 => AdminQuestionsView(
              key: const ValueKey('admin-panel-1'),
              onOpenTalk: () => setState(() => _index = 1),
              onQuestionPage: (on) => setState(() => _questionPage = on),
            ),
            3 => const AdminTasksView(key: ValueKey('admin-panel-2')),
            4 => const AdminCardsView(key: ValueKey('admin-panel-4')),
            5 => const AdminMockView(key: ValueKey('admin-panel-5')),
            _ => const AdminDashboardView(key: ValueKey('admin-panel-3')),
          },
        },
      ),
      // No empty bar on a full page: any bottom bar takes the body's bottom inset.
      bottomNavigationBar:
          gate == AdminGate.ready &&
              (!full || ref.watch(adminMockUndoProvider) != null)
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The bottom bar below takes the phone's bottom edge itself.
                // A chat lays it over its messages itself (nothing moves).
                if (_index != 1) AdminUndoBar(safeBottom: full),
                if (!full)
                  AdminBottomBar(
                    order: adminBarOrder(panels.seen),
                    selected: _index,
                    onSelected: (i) {
                      ref.read(adminMockUndoProvider.notifier).clear();
                      setState(() => _index = i);
                    },
                    onReorder: ref
                        .read(adminPanelsProvider.notifier)
                        .setBarOrder,
                    destinations: {
                      0: NavigationDestination(
                        icon: const Icon(Icons.dashboard_outlined),
                        selectedIcon: const Icon(Icons.dashboard_rounded),
                        label: l.adminDashboard,
                      ),
                      1: NavigationDestination(
                        icon: _badged(
                          const Icon(Icons.chat_bubble_outline_rounded),
                          openTab == 'talk' ? 0 : counts['talk'] ?? 0,
                        ),
                        selectedIcon: const Icon(Icons.chat_bubble_rounded),
                        label: l.adminTalk,
                      ),
                      2: NavigationDestination(
                        icon: _badged(
                          const Icon(Icons.help_outline_rounded),
                          panels.unansweredQuestions,
                        ),
                        selectedIcon: _badged(
                          const Icon(Icons.help_rounded),
                          panels.unansweredQuestions,
                        ),
                        label: l.adminQuestions,
                      ),
                      3: NavigationDestination(
                        icon: _badged(
                          const Icon(Icons.checklist_rounded),
                          openTab == 'tasks' ? 0 : counts['tasks'] ?? 0,
                        ),
                        selectedIcon: const Icon(Icons.checklist_rounded),
                        label: l.adminTasks,
                      ),
                      4: NavigationDestination(
                        icon: const Icon(Icons.style_outlined),
                        selectedIcon: const Icon(Icons.style_rounded),
                        label: l.adminCards,
                      ),
                      5: NavigationDestination(
                        icon: _badged(
                          const Icon(Icons.science_outlined),
                          mockCount,
                        ),
                        selectedIcon: _badged(
                          const Icon(Icons.science_rounded),
                          mockCount,
                        ),
                        label: l.adminMockTab,
                      ),
                    },
                  ),
              ],
            )
          : null,
    );
  }

  void _reopen() => ref
      .read(adminPanelsProvider.notifier)
      .open(AppLocalizations.of(context).adminUnlockReason);
}

/// The icon with the number of new items on it; no badge at 0.
Widget _badged(Widget icon, int n) =>
    n == 0 ? icon : Badge(label: Text('$n'), child: icon);

class _Message extends StatelessWidget {
  const _Message({required this.text, this.buttonLabel, this.onPressed});

  final String text;
  final String? buttonLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted),
            ),
            if (buttonLabel != null) ...[
              const SizedBox(height: 24),
              FilledButton(
                key: const ValueKey('admin-message-button'),
                onPressed: onPressed,
                child: Text(buttonLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The connection icon in the top bar: exactly one state at a time.
class _ConnIcon extends StatelessWidget {
  const _ConnIcon(this.conn, this.mutedColor, this.onTap);

  final AdminConn conn;
  final Color mutedColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (key, icon, color, label) = switch (conn) {
      AdminConn.connected => (
        'connected',
        Icons.cloud_done_rounded,
        Colors.green,
        l.adminConnConnected,
      ),
      AdminConn.connecting => (
        'connecting',
        Icons.cloud_sync_rounded,
        Colors.orange,
        l.adminConnConnecting,
      ),
      AdminConn.offline => (
        'offline',
        Icons.cloud_off_rounded,
        mutedColor,
        l.adminConnOffline,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Semantics(
        label: label,
        button: true,
        onTap: onTap,
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, key: ValueKey('admin-conn-$key'), color: color),
          ),
        ),
      ),
    );
  }
}

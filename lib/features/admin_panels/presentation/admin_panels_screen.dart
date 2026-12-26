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
import 'admin_conn_icon.dart';
import 'admin_conn_sheet.dart';
import 'admin_dashboard_view.dart';
import 'admin_english.dart';
import 'admin_kept_pages.dart';
import 'admin_link_view.dart';
import 'admin_mock_view.dart';
import 'admin_preview_page.dart';
import 'admin_questions_view.dart';
import 'admin_talk_view.dart';
import 'admin_tasks_view.dart';
import 'admin_undo_bar.dart';

/// Opens Admin Panels. Everything inside is English whatever the app language
/// is (owner Q-M-00509); sheets and dialogs opened from inside re-apply it.
Future<void> showAdminPanels(BuildContext context) => Navigator.of(context)
    .push<void>(
      MaterialPageRoute(
        builder: (ctx) => adminEnglish(ctx, const AdminPanelsScreen()),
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
  // what stays open in each panel; a lock forgets it
  AdminKeptPages _kept = AdminKeptPages();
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
    // a new link or a wipe drops the snapshot: nothing of the old one is reopened
    ref.listen(adminPanelsProvider.select((s) => s.hasSnapshot), (was, now) {
      if (was == true && !now) _kept = AdminKeptPages();
    });
    // A take-back hides the computer's "approved" until the computer drops it.
    ref.listen(
      adminPanelsProvider.select(
        (s) => (
          s.snapshot.dashboard?.mockApproved,
          s.snapshot.dashboard?.mockTakenBack,
          s.snapshot.dashboard?.mockTakenBackIds,
        ),
      ),
      (_, lists) {
        final (listed, takenBack, takenBackIds) = lists;
        if (listed == null) return;
        unawaited(
          ref
              .read(adminFilesProvider.notifier)
              .settleTakenBack(
                listed,
                takenBack ?? const {},
                takenBackIds ?? const {},
              ),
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
    if (gate != AdminGate.ready) _kept = AdminKeptPages();
    final full = _questionPage;
    return Scaffold(
      backgroundColor: t.background,
      appBar: full
          ? null
          : AppBar(
              // The open panel's own name; "Admin Panels" while none is open.
              title: Text(
                gate != AdminGate.ready
                    ? l.adminTitle
                    : switch (_index) {
                        0 => l.adminDashboard,
                        1 => l.adminTalk,
                        2 => l.adminQuestions,
                        3 => l.adminTasks,
                        4 => l.adminCards,
                        _ => l.adminMockTab,
                      },
              ),
              actions: [
                if (gate == AdminGate.ready)
                  AdminConnIcon(panels.conn, () async {
                    final n = ref.read(adminPanelsProvider.notifier);
                    await n.reconnect();
                    final miss = n.directMiss;
                    if (miss != null && context.mounted) {
                      await showAdminConnSheet(context, miss);
                    }
                  }),
              ],
            ),
      // Every page runs on behind the floating bar.
      extendBody: true,
      body: SafeArea(
        bottom: gate != AdminGate.ready,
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
            1 => AdminTalkView(
              key: const ValueKey('admin-panel-0'),
              kept: _kept,
            ),
            2 => AdminQuestionsView(
              key: const ValueKey('admin-panel-1'),
              kept: _kept,
              onOpenTalk: () => setState(() => _index = 1),
              onQuestionPage: (on) => setState(() => _questionPage = on),
            ),
            3 => AdminTasksView(
              key: const ValueKey('admin-panel-2'),
              kept: _kept,
            ),
            4 => AdminCardsView(
              key: const ValueKey('admin-panel-4'),
              kept: _kept,
            ),
            5 => AdminMockView(
              key: const ValueKey('admin-panel-5'),
              kept: _kept,
            ),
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
                      _onBar(i);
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
                          panels.tasksWaiting,
                        ),
                        selectedIcon: _badged(
                          const Icon(Icons.checklist_rounded),
                          panels.tasksWaiting,
                        ),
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

  void _onBar(int i) {
    if (i != _index) {
      setState(() => _index = i);
      return;
    }
    // The panel's own button closes its open page the way the page's back
    // arrow does. On the list nothing holds this route back: no pop.
    if (ModalRoute.of(context)?.popDisposition ==
        RoutePopDisposition.doNotPop) {
      unawaited(Navigator.of(context).maybePop());
    }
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
                // The brand gradient, darkened until white reads at 4.5.
                style: FilledButton.styleFrom(
                  backgroundBuilder: (context, states, child) => DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          SisBrand.forWhiteText(t.brandDeep),
                          SisBrand.forWhiteText(t.brand),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: child,
                  ),
                ),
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

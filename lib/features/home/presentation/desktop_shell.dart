import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/brand.dart';
import '../../../app/desktop/chat_pane.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';

/// The window width from which the list and the open chat stand side by side.
const desktopTwoPaneWidth = 760.0;

/// The width of the list beside a chat in a window [width] wide.
double desktopListWidth(double width) => (width * 0.3).clamp(320.0, 400.0);

/// The app on a computer: the chat list and the open chat side by side, or one
/// of them in a narrow window.
///
/// Each side has its own Navigator, so new chat, settings and the other pages
/// opened from the list stay in the list's column, and a chat's pages stay in
/// the chat's. Both are always in the tree at the same place: resizing only
/// moves them, so the open chat, its scroll place and the typed text stay.
class DesktopShell extends ConsumerStatefulWidget {
  const DesktopShell({super.key, required this.list});

  /// The chat list screen (the phone's home screen).
  final Widget list;

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell> {
  final _listNavigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final pane = ref.watch(chatPaneProvider);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= desktopTwoPaneWidth;
        final listWidth = wide ? desktopListWidth(box.maxWidth) : box.maxWidth;
        return ValueListenableBuilder<int>(
          valueListenable: pane.depth,
          builder: (context, depth, _) {
            final chatOpen = depth > 0;
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: listWidth,
                  child: _Side(
                    shown: wide || !chatOpen,
                    size: Size(listWidth, box.maxHeight),
                    child: Navigator(
                      key: _listNavigator,
                      onGenerateRoute: (_) =>
                          MaterialPageRoute<void>(builder: (_) => widget.list),
                    ),
                  ),
                ),
                Positioned(
                  left: wide ? listWidth : 0,
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: _Side(
                    shown: wide || chatOpen,
                    size: Size(
                      wide ? box.maxWidth - listWidth : box.maxWidth,
                      box.maxHeight,
                    ),
                    child: ChatPaneScope(
                      wide: wide,
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          border: wide
                              ? Border(
                                  left: BorderSide(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outline,
                                  ),
                                )
                              : null,
                        ),
                        child: Navigator(
                          key: pane.navigatorKey,
                          observers: [pane.observer],
                          onGenerateRoute: (_) => ChatPaneRoute<void>(
                            builder: (_) => const _NoChatOpen(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// One side of the window. Its pages measure themselves by the side, not by
/// the whole window; a hidden side keeps its state but takes no clicks, focus
/// or frames.
class _Side extends StatelessWidget {
  const _Side({required this.shown, required this.size, required this.child});

  final bool shown;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !shown,
    child: TickerMode(
      enabled: shown,
      child: ExcludeFocus(
        excluding: !shown,
        child: ClipRect(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: size),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// The chat side while no chat is open.
class _NoChatOpen extends StatelessWidget {
  const _NoChatOpen();

  @override
  Widget build(BuildContext context) {
    final brand = SisBrand.of(context);
    return Scaffold(
      body: SisGlow(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SisLogo(size: 72),
              const SizedBox(height: 20),
              Text(
                AppLocalizations.of(context).desktopNoChat,
                key: const ValueKey('desktop-no-chat'),
                style: TextStyle(color: brand.muted, fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

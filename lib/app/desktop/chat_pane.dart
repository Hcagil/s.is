import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where a chat opens. On a phone there is no pane: a chat is a page of the
/// app's one Navigator. On a computer the chat has its own Navigator beside
/// the list, held here while the desktop shell is on screen.
final chatPaneProvider = Provider<ChatPane>((ref) {
  final pane = ChatPane();
  ref.onDispose(pane.dispose);
  return pane;
});

class ChatPane {
  final navigatorKey = GlobalKey<NavigatorState>();

  /// How many pages lie on the empty pane: 0 = no chat is open.
  final depth = ValueNotifier<int>(0);

  late final NavigatorObserver observer = _PaneObserver(this);
  final _routes = <Route<dynamic>>[];

  /// The pane's Navigator, or null on a phone.
  NavigatorState? get navigator => navigatorKey.currentState;

  /// The Navigator a chat opened from [context] belongs to.
  NavigatorState navigatorFor(BuildContext context) =>
      navigator ?? Navigator.of(context);

  /// Whether [context] is itself inside the pane (a page over the open chat).
  bool holds(BuildContext context) {
    final nav = navigator;
    return nav != null && Navigator.maybeOf(context) == nav;
  }

  /// Takes every page off the pane in this frame, with no transition.
  void clear() {
    final nav = navigator;
    if (nav == null) return;
    for (final r in List.of(_routes.reversed)) {
      if (!r.isFirst) nav.removeRoute(r);
    }
  }

  /// Back to the open chat itself, from any page over it.
  void toChat() {
    if (_routes.length < 2) return;
    final chat = _routes[1];
    navigator?.popUntil((r) => r == chat || r.isFirst);
  }

  /// The pages in the pane, the empty one first.
  List<Route<dynamic>> get routes => List.unmodifiable(_routes);

  /// Called when a page came or went (RouteStack listens).
  VoidCallback? onRoutes;

  void _changed() {
    onRoutes?.call();
    final n = _routes.isEmpty ? 0 : _routes.length - 1;
    if (depth.value == n) return;
    // A page can be pushed or removed while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) depth.value = _routes.isEmpty ? 0 : _routes.length - 1;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _disposed = false;

  void dispose() {
    _disposed = true;
    depth.dispose();
  }
}

class _PaneObserver extends NavigatorObserver {
  _PaneObserver(this.pane);

  final ChatPane pane;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pane._routes.add(route);
    pane._changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pane._routes.remove(route);
    pane._changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pane._routes.remove(route);
    pane._changed();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : pane._routes.indexOf(oldRoute);
    if (newRoute == null) return;
    if (i >= 0) {
      pane._routes[i] = newRoute;
    } else {
      pane._routes.add(newRoute);
    }
    pane._changed();
  }
}

/// Tells a page in the chat pane whether the list is beside it.
class ChatPaneScope extends InheritedWidget {
  const ChatPaneScope({super.key, required this.wide, required super.child});

  final bool wide;

  /// True when the page of [context] is the open chat with the list beside it:
  /// there is nowhere to go back to, so it shows no back arrow. False on a
  /// phone.
  static bool isRootBesideList(BuildContext context, WidgetRef ref) {
    final scope = context.dependOnInheritedWidgetOfExactType<ChatPaneScope>();
    if (scope == null || !scope.wide) return false;
    final routes = ref.read(chatPaneProvider)._routes;
    return routes.length > 1 && routes[1] == ModalRoute.of(context);
  }

  @override
  bool updateShouldNotify(ChatPaneScope old) => old.wide != wide;
}

/// The page of a chat opened beside the list: it is simply there, with no
/// slide, the way a computer app switches between chats.
class ChatPaneRoute<T> extends PageRouteBuilder<T> {
  ChatPaneRoute({super.settings, required WidgetBuilder builder})
    : super(
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      );
}

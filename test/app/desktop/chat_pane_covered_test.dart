// On a computer the chat lies in a pane beside the list: a page over it, in
// the pane or over the whole window, covers it as on a phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/desktop/chat_pane.dart';
import 'package:sis/app/route_stack.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

class _Me extends CurrentUserId {
  @override
  String? build() => 'me';
}

void main() {
  testWidgets('a page over the chat covers it; a dialog and the list do not', (
    t,
  ) async {
    final container = ProviderContainer(
      overrides: [currentUserIdProvider.overrideWith(_Me.new)],
    );
    addTearDown(container.dispose);
    final stack = container.read(routeStackProvider);
    final pane = container.read(chatPaneProvider);
    bool covered() => container.read(chatCoveredProvider);
    final list = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(
        navigatorObservers: [stack],
        home: Row(
          children: [
            Expanded(
              child: Navigator(
                key: list,
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => const Text('list')),
              ),
            ),
            Expanded(
              child: Navigator(
                key: pane.navigatorKey,
                observers: [pane.observer],
                onGenerateRoute: (_) =>
                    ChatPaneRoute<void>(builder: (_) => const Text('none')),
              ),
            ),
          ],
        ),
      ),
    );
    Route<void> page(String name, [RouteSettings? settings]) =>
        MaterialPageRoute<void>(settings: settings, builder: (_) => Text(name));

    expect(covered(), isFalse);
    pane.navigator!.push(
      ChatPaneRoute<void>(
        settings: chatPage,
        builder: (_) => const Text('chat'),
      ),
    );
    await t.pumpAndSettle();
    expect(covered(), isFalse, reason: 'the chat itself');

    pane.navigator!.push(page('group info'));
    await t.pumpAndSettle();
    expect(covered(), isTrue, reason: 'a page in the pane');
    pane.toChat();
    await t.pumpAndSettle();
    expect(covered(), isFalse);

    stack.navigator!.push(page('photo', fullScreenMedia));
    await t.pumpAndSettle();
    expect(covered(), isTrue, reason: 'a page over the window');
    stack.navigator!.pop();
    await t.pumpAndSettle();
    expect(covered(), isFalse);

    list.currentState!.push(page('settings'));
    await t.pumpAndSettle();
    expect(covered(), isFalse, reason: 'the list side is beside it');

    showDialog<void>(
      context: pane.navigator!.context,
      builder: (_) => const Text('sure?'),
    );
    await t.pumpAndSettle();
    expect(covered(), isFalse, reason: 'a dialog leaves it visible');

    pane.navigator!.push(page('group info'));
    await t.pumpAndSettle();
    pane.clear();
    await t.pumpAndSettle();
    expect(covered(), isFalse, reason: 'no chat is open');
  });
}

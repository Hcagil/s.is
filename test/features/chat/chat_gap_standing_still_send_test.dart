import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/delivery_tick.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/delivery.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/fakes.dart';
import 'chat_gap_screen_rig.dart';

class SlowSend extends ChatFake {
  final gate = Completer<void>();

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    await gate.future;
    return const Err(NetworkFailure('no', retryable: false));
  }
}

void main() {
  testWidgets('a send that fails shows at once while reading further up', (
    WidgetTester t,
  ) async {
    await openChat(t, fake: SlowSend());

    await t.enterText(find.byType(TextField), 'mine');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('composer-send')));
    await still(t);
    final slow = chat as SlowSend;
    await t.drag(list(), const Offset(0, 150));
    await still(t);
    expect(
      find.text('mine', findRichText: true, skipOffstage: false),
      findsOneWidget,
    );
    Delivery tick() => t
        .widget<DeliveryTick>(
          find.byWidgetPredicate((w) => w is DeliveryTick, skipOffstage: false),
        )
        .delivery;
    expect(tick(), Delivery.pending);
    slow.gate.complete();
    await still(t);
    expect(
      find.byWidgetPredicate((w) => w is DeliveryTick, skipOffstage: false),
      findsNothing,
      reason: 'the waiting row leaves at once',
    );
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      'mine',
      reason: 'the text is back',
    );
    expect(
      find.text('no', skipOffstage: false),
      findsOneWidget,
      reason: 'the reason',
    );
    expect(up(t), greaterThan(50), reason: 'pulled to the bottom');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await t.pump(const Duration(minutes: 10));
  });
}

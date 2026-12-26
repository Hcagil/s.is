import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart';

const good = TextStyle(fontSize: 14, height: 20 / 14, color: Colors.black);

Future<void> show(WidgetTester t, Widget body) async {
  t.view.devicePixelRatio = 1.0;
  t.view.physicalSize = const Size(360, 800);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(backgroundColor: Colors.white, body: body),
    ),
  );
}

void main() {
  testWidgets('clean page has no fault', (tester) async {
    await show(
      tester,
      Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          children: [
            Text('hello', style: good),
            SizedBox(
              height: 48,
              width: 200,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: Center(child: Text('tap', style: good)),
              ),
            ),
          ],
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f, isEmpty);
  });

  testWidgets('a wrong size is named', (tester) async {
    await show(
      tester,
      Center(
        child: Text(
          'big',
          style: TextStyle(fontSize: 17, height: 24 / 17, color: Colors.black),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.single, startsWith('kind: "big"'));
  });

  testWidgets('a wrong weight is named', (tester) async {
    await show(
      tester,
      Center(
        child: Text(
          'heavy',
          style: TextStyle(
            fontSize: 14,
            height: 20 / 14,
            fontWeight: FontWeight.w700,
            color: Colors.black,
          ),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.single, startsWith('kind:'));
  });

  testWidgets('weak contrast is named', (tester) async {
    await show(
      tester,
      Center(
        child: Text(
          'faint',
          style: good.copyWith(color: const Color(0xFFBBBBBB)),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.single, startsWith('contrast:'));
  });

  testWidgets('selectable text is not a touch area', (tester) async {
    await show(tester, Center(child: SelectableText('pick me', style: good)));
    final f = await pageFaults(tester);
    expect(f, isEmpty);
  });

  testWidgets('a low tap area is named', (tester) async {
    await show(
      tester,
      Center(
        child: SizedBox(
          height: 40,
          width: 200,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: Center(child: Text('tap', style: good)),
          ),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.single, startsWith('touch:'));
  });

  testWidgets('cut text is named', (tester) async {
    await show(
      tester,
      Center(
        child: SizedBox(
          width: 60,
          child: Text(
            'a very long line of words here',
            style: good,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.single, startsWith('cut:'));
  });

  testWidgets('an overflow is named', (tester) async {
    await show(
      tester,
      Center(
        child: SizedBox(
          width: 100,
          child: Row(
            children: [
              SizedBox(width: 80, height: 10),
              SizedBox(width: 80, height: 10),
            ],
          ),
        ),
      ),
    );
    final f = await pageFaults(tester);
    expect(f.any((s) => s.startsWith('layout:')), isTrue);
  });
}

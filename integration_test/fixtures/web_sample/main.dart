// A made-up two-page web sample for integration_test/web_page_ios_check_test.dart.
// .github/workflows/web-page-on-iphone.yml builds it and packs it as
// web_sample.zip next to this file; the zip is never kept in git.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void setTitle(String label, Color color) {
  SystemChrome.setApplicationSwitcherDescription(
    ApplicationSwitcherDescription(
      label: label,
      primaryColor: color.toARGB32(),
    ),
  );
}

void main() {
  runApp(
    MaterialApp(
      title: 'loading',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Inter'),
      home: SamplePage(
        title: 'page-one',
        label: 'Page one',
        color: Color(0xFF0033CC),
        next: ScrollPage(),
      ),
    ),
  );
}

class SamplePage extends StatefulWidget {
  const SamplePage({
    super.key,
    required this.title,
    required this.label,
    required this.color,
    required this.next,
  });

  final String title;
  final String label;
  final Color color;
  final Widget next;

  @override
  State<SamplePage> createState() => _SamplePageState();
}

class _SamplePageState extends State<SamplePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setTitle(widget.title, widget.color);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.color,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => widget.next));
        },
        child: SizedBox.expand(
          child: Align(
            alignment: const Alignment(0, -0.5),
            // A few frames at the start, as a real page has: one single still frame stayed blank in WebKit.
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: const Duration(milliseconds: 600),
              builder: (_, v, child) => Opacity(opacity: v, child: child),
              child: Text(
                widget.label,
                style: const TextStyle(color: Colors.white, fontSize: 40),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ScrollPage extends StatefulWidget {
  const ScrollPage({super.key});

  @override
  State<ScrollPage> createState() => _ScrollPageState();
}

class _ScrollPageState extends State<ScrollPage> {
  final ScrollController _controller = ScrollController();
  bool _scrolledTitleSet = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setTitle('page-two', const Color(0xFF00AA33));
    });
  }

  void _onScroll() {
    if (_scrolledTitleSet || _controller.offset <= 100) return;
    _scrolledTitleSet = true;
    setTitle('page-two-scrolled', const Color(0xFF00AA33));
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          controller: _controller,
          padding: EdgeInsets.zero,
          children: [
            Container(
              height: constraints.maxHeight,
              color: const Color(0xFF00AA33),
              alignment: const Alignment(0, -0.5),
              child: const Text(
                'Page two',
                style: TextStyle(color: Colors.white, fontSize: 40),
              ),
            ),
            Container(
              height: constraints.maxHeight,
              color: const Color(0xFF8800AA),
              alignment: Alignment.center,
              child: const Text(
                'Page two, further down',
                style: TextStyle(color: Colors.white, fontSize: 24),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

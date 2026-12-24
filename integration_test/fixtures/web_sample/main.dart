// A made-up two-page web sample for integration_test/web_page_ios_check_test.dart.
// .github/workflows/web-page-on-iphone.yml builds it and packs it as
// web_sample.zip next to this file; the zip is never kept in git.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
        next: SamplePage(
          title: 'page-two',
          label: 'Page two',
          color: Color(0xFF00AA33),
        ),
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
    this.next,
  });

  final String title;
  final String label;
  final Color color;
  final Widget? next;

  @override
  State<SamplePage> createState() => _SamplePageState();
}

class _SamplePageState extends State<SamplePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(
          label: widget.title,
          primaryColor: widget.color.toARGB32(),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.color,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.next == null
            ? null
            : () {
                Navigator.of(
                  context,
                ).push(MaterialPageRoute<void>(builder: (_) => widget.next!));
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

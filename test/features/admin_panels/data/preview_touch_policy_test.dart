import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/webview_preview.dart';

void main() {
  test('previewTouchPolicy returns doNotBlockGesture on iPhone', () {
    final policy = previewTouchPolicy(iPhone: true);
    expect(policy, UiKitViewGestureBlockingPolicy.doNotBlockGesture);
  });

  test('previewTouchPolicy returns null when not on iPhone', () {
    final policy = previewTouchPolicy(iPhone: false);
    expect(policy, isNull);
  });
}

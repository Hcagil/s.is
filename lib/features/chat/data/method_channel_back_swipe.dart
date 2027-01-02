import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Tells Android which parts of the screen the back swipe must leave alone:
/// [rects] is left, top, right, bottom, ... in physical pixels; empty gives
/// them back. A phone that cannot do it behaves as before.
Future<void> keepFromBackSwipe(Int32List rects) async {
  try {
    await const MethodChannel('sis/external_picker')
        .invokeMethod<void>('setBackSwipeExclusion', rects);
  } on PlatformException {
    // As before: the back swipe wins.
  } on MissingPluginException {
    // Not Android.
  }
}

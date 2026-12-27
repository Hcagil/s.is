import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps [rects] (left, top, right, bottom, ... in physical pixels) from the
/// phone's back swipe; an empty list gives them back. Set in main.dart.
final backSwipeExclusionProvider = Provider<void Function(Int32List rects)>(
  (_) => (_) {},
);

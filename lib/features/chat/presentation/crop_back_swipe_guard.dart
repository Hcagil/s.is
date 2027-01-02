import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/back_swipe_exclusion.dart';
import 'crop_frame.dart';

/// Keeps the crop frame's side areas from the back swipe while the cropper is
/// open: sent after each build, given back on close and in the background.
class CropBackSwipeGuard extends ConsumerStatefulWidget {
  /// Creates the guard; it fills the shown photo.
  const CropBackSwipeGuard({super.key, required this.frame});

  /// The crop frame in this widget's own coordinates.
  final Rect frame;

  @override
  ConsumerState<CropBackSwipeGuard> createState() => _CropBackSwipeGuardState();
}

class _CropBackSwipeGuardState extends ConsumerState<CropBackSwipeGuard> {
  late final void Function(Int32List) _keep;
  late final AppLifecycleListener _life;
  Int32List _sent = Int32List(0);

  @override
  void initState() {
    super.initState();
    _keep = ref.read(backSwipeExclusionProvider);
    _life = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          setState(() {});
        } else {
          _send(Int32List(0));
        }
      },
    );
  }

  void _send(Int32List rects) {
    if (listEquals(rects, _sent)) return;
    _sent = rects;
    _keep(rects);
  }

  void _report() {
    if (!mounted) return;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    final box = context.findRenderObject()! as RenderBox;
    final ratio = View.of(context).devicePixelRatio;
    final frame = widget.frame.shift(box.localToGlobal(Offset.zero));
    _send(
      Int32List.fromList([
        for (final a in backSwipeAreas(frame)) ...[
          (a.left * ratio).round(),
          (a.top * ratio).round(),
          (a.right * ratio).round(),
          (a.bottom * ratio).round(),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return const SizedBox.expand();
  }

  @override
  void dispose() {
    _send(Int32List(0));
    _life.dispose();
    super.dispose();
  }
}

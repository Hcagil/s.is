import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/admin_talk_sending.dart';

/// Counts the owner's presses on Send in [conv], and holds the row the list
/// is anchored at: the newest one when it opened or he last sent. Rows added
/// after it do not move what is being read.
class AdminOwnSends extends ConsumerStatefulWidget {
  const AdminOwnSends({
    super.key,
    required this.conv,
    required this.rows,
    this.opensAt,
    required this.builder,
  });

  final String conv;

  /// Row ids, oldest first.
  final List<String> rows;

  /// The row a question names, or null. The list goes there until the owner's
  /// first touch; what arrives after that never moves him to another row.
  final String? opensAt;
  final Widget Function(int sends, String? anchored, bool atOpened) builder;

  @override
  ConsumerState<AdminOwnSends> createState() => _AdminOwnSendsState();
}

class _AdminOwnSendsState extends ConsumerState<AdminOwnSends> {
  int _sends = 0;
  String? _anchored;
  bool _touched = false;
  bool _atOpened = false;

  // Anywhere on the page: typing starts with a touch of the box.
  void _onPointer(PointerEvent e) => _touched |= e is PointerDownEvent;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(adminSendPressProvider, (_, now) {
      if (now.conv != widget.conv) return;
      setState(() {
        _sends++;
        _anchored = null;
      });
    });
    final asked = _touched ? null : widget.opensAt;
    if (asked != null && asked != _anchored) {
      _atOpened = true;
      _anchored = asked;
    } else if (!widget.rows.contains(_anchored)) {
      // Gone or not yet chosen: the newest row.
      _atOpened = false;
      _anchored = widget.rows.lastOrNull;
    }
    return widget.builder(_sends, _anchored, _atOpened);
  }
}

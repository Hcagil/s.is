import 'package:flutter/foundation.dart';

/// Printed in every build (see startup_marks.dart): the row kind only, never
/// ids or error text.
void logBackupReadFailed(String kind) =>
    debugPrint('sis.backup $kind read failed');

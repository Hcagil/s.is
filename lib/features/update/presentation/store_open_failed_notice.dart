import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';

/// Says that the store page (Play, or TestFlight on iPhone) could not be opened.
void showStoreOpenFailed(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  showSisNotice(
    context,
    defaultTargetPlatform == TargetPlatform.iOS
        ? l10n.updateTestFlightOpenFailed
        : l10n.updatePlayOpenFailed,
    isError: true,
  );
}

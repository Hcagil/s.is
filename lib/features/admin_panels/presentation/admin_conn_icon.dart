import 'package:flutter/material.dart';

import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_state.dart';

/// The connection icon in the top bar: its shape, colour and words say which
/// way the last read came.
class AdminConnIcon extends StatelessWidget {
  const AdminConnIcon(this.conn, this.onTap, {super.key});
  final AdminConn conn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final light = Theme.of(context).brightness == Brightness.light;
    final (key, icon, color, label) = switch (conn) {
      AdminConn.direct => (
        'direct',
        Icons.link_rounded,
        light ? SisConnection.connectedOnLight : SisConnection.connectedOnDark,
        l.adminConnDirect,
      ),
      AdminConn.cloud => (
        'cloud',
        Icons.cloud_rounded,
        light ? SisConnection.cloudOnLight : SisConnection.cloudOnDark,
        l.adminConnCloud,
      ),
      AdminConn.connecting => (
        'connecting',
        Icons.sync_rounded,
        light
            ? SisConnection.connectingOnLight
            : SisConnection.connectingOnDark,
        l.adminConnConnecting,
      ),
      AdminConn.offline => (
        'offline',
        Icons.cloud_off_rounded,
        SisConnection.offline,
        l.adminConnOffline,
      ),
    };
    return Padding(
      // 12 + the 12 around the icon: it stays 24 from the edge.
      padding: const EdgeInsets.only(right: 12),
      child: Semantics(
        label: label,
        button: true,
        onTap: onTap,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          // Opaque: the default box lets the page text show through.
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.inverseSurface,
            borderRadius: BorderRadius.circular(SisSizes.radiusTag),
          ),
          textStyle: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onInverseSurface),
          child: InkResponse(
            onTap: onTap,
            radius: 24,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(icon, key: ValueKey('admin-conn-$key'), color: color),
            ),
          ),
        ),
      ),
    );
  }
}

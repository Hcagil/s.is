import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/settings_row.dart';
import '../application/device_check_controller.dart';
import 'device_check_page.dart';

/// Settings entry; shown only when the server says so.
class DeviceCheckRow extends ConsumerWidget {
  const DeviceCheckRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(deviceCheckAllowedProvider).value ?? false)) {
      return const SizedBox.shrink();
    }
    return SisSettingsRow(
      key: const ValueKey('settings-device-check'),
      icon: Icons.science_outlined,
      title: 'Device check',
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const DeviceCheckPage())),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/device_check_controller.dart';
import '../domain/device_tries.dart';

// The six text kinds of Admin Panels (card R-173).
const _pageName = TextStyle(
  fontSize: 18,
  fontWeight: FontWeight.w700,
  height: 24 / 18,
);
const _heading = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w700,
  height: 24 / 16,
);
const _text = TextStyle(
  fontSize: 14,
  fontWeight: FontWeight.w400,
  height: 20 / 14,
);
// A button style replaces the theme's text style, so the font is named here.
const _button = TextStyle(
  fontFamily: 'Inter',
  fontSize: 14,
  fontWeight: FontWeight.w500,
  height: 20 / 14,
);
const _note = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w400,
  height: 16 / 13,
);

const _tried = <(String, String)>[
  ('synced', 'iPhone key safe (iCloud)'),
  ('kept', 'Kept on this phone'),
  ('drive', 'Google Drive'),
  ('block', 'Google key store (Block Store)'),
  ('speed', 'Speed'),
];

String _stateWords(TryState state) => switch (state) {
  TryState.works => 'Works',
  TryState.doesNot => 'Does not work',
  TryState.notHere => 'Not possible here',
};

String _seconds(Duration time) {
  if (time.inMilliseconds < 100) return 'under 0.1 s';
  return '${(time.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

String _report(String facts, Map<String, TryResult> results) {
  final lines = <String>['Device check', if (facts.isNotEmpty) facts];
  for (final (row, heading) in _tried) {
    final result = results[row];
    if (result == null) {
      lines.add('$heading: not tried');
    } else {
      final time = result.time;
      final took = time == null ? '' : ' (${_seconds(time)})';
      lines.add(
        '$heading: ${_stateWords(result.state)}. ${result.reason}$took',
      );
    }
  }
  return lines.join('\n');
}

ButtonStyle get _buttonStyle => const ButtonStyle(
  textStyle: WidgetStatePropertyAll(_button),
  minimumSize: WidgetStatePropertyAll(Size(48, 48)),
);

class DeviceCheckPage extends ConsumerStatefulWidget {
  const DeviceCheckPage({super.key});

  @override
  ConsumerState<DeviceCheckPage> createState() => _DeviceCheckPageState();
}

class _DeviceCheckPageState extends ConsumerState<DeviceCheckPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(deviceCheckProvider.notifier).open();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deviceCheckProvider);
    final notifier = ref.read(deviceCheckProvider.notifier);
    final busy = state.running != null;
    final note = _note.copyWith(color: SisBrand.of(context).muted);

    Widget tryButton(
      String label,
      String row,
      Future<TryResult> Function(DeviceTries tries, bool Function() stopped)
      action,
    ) => OutlinedButton(
      style: _buttonStyle,
      onPressed: busy ? null : () => notifier.run(row, action),
      child: Text(label),
    );

    List<Widget> itemButtons(String row, TestItem item) => [
      tryButton('Write', row, (t, _) => t.write(item)),
      tryButton('Read', row, (t, _) => t.read(item)),
      tryButton('Delete', row, (t, _) => t.delete(item)),
    ];

    Widget block(
      String row,
      String heading,
      String line,
      List<Widget> buttons,
    ) {
      final result = state.results[row];
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading, style: _heading),
            Text(line, style: _text),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: buttons),
            if (state.running == row)
              const Text('Working...', style: _text)
            else if (result != null) ...[
              const SizedBox(height: 8),
              Text(
                '${_stateWords(result.state)}. ${result.reason}',
                style: _text,
              ),
              if (result.time case final time?)
                Text(_seconds(time), style: note),
            ],
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Device check', style: _pageName)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Test data only. Nothing from your chats is used.',
              style: _text,
            ),
            if (state.facts.isNotEmpty) Text(state.facts, style: note),
            const SizedBox(height: 16),
            FilledButton(
              style: _buttonStyle,
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: _report(state.facts, state.results)),
                );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Copied.')));
              },
              child: const Text('Copy results'),
            ),
            block(
              'synced',
              'iPhone key safe (iCloud)',
              'Does a key stay after sign-out and a new install?',
              itemButtons('synced', TestItem.synced),
            ),
            block(
              'kept',
              'Kept on this phone',
              'Does a key stay after you sign out?',
              itemButtons('kept', TestItem.kept),
            ),
            block(
              'drive',
              'Google Drive',
              'Can SIS keep a key in its own hidden folder there? '
                  'Google asks only when you tap Ask Google.',
              [
                tryButton('Ask Google', 'drive', (t, _) => t.askDrive()),
                ...itemButtons('drive', TestItem.drive),
                tryButton('List', 'drive', (t, _) => t.listDrive()),
              ],
            ),
            block(
              'block',
              'Google key store (Block Store)',
              'Does a key stay, and can Google copy it locked to a new phone? '
                  'Also the try for the Huawei.',
              [
                ...itemButtons('block', TestItem.blockStore),
                tryButton('Check', 'block', (t, _) => t.blockStoreStatus()),
              ],
            ),
            block(
              'speed',
              'Speed',
              'How fast this phone locks and unlocks files.',
              [
                for (final mb in const [5, 50, 200])
                  tryButton(
                    'Test $mb MB',
                    'speed',
                    (t, stopped) => t.speed(mb, stopped),
                  ),
                if (state.running == 'speed')
                  TextButton(
                    style: _buttonStyle,
                    onPressed: notifier.stop,
                    child: const Text('Stop'),
                  ),
              ],
            ),
            block(
              'cleanup',
              'Clean up',
              'Removes the test items from this phone and from Drive.',
              [
                tryButton('Clean up', 'cleanup', (t, _) async {
                  // Every place is tried; the first failure is the answer.
                  TryResult? failed;
                  for (final item in TestItem.values) {
                    final result = await t.delete(item);
                    if (result.state == TryState.doesNot) failed ??= result;
                  }
                  return failed ?? const TryResult(TryState.works, 'Deleted.');
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

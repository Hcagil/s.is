import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_pc.dart';
import 'admin_pc_lines.dart';

/// The computer's own numbers on the Dashboard.
class AdminPcBox extends StatelessWidget {
  const AdminPcBox({super.key, required this.pc, required this.nowSec});

  final AdminPc? pc;
  final int nowSec;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final p = pc;
    final fresh = p != null && !p.isStale(nowSec) && p.at != null;
    final time = fresh
        ? DateFormat.Hm(l.localeName)
              .format(DateTime.fromMillisecondsSinceEpoch(p.at! * 1000))
        : '';
    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(
          l.adminPcTitle,
          style: text.titleMedium,
          semanticsLabel: fresh ? l.adminPcA11yTitle(time) : null,
        ),
        if (fresh)
          ExcludeSemantics(
            child: Text(l.adminPcTime(time), style: text.bodySmall),
          ),
      ],
    );

    return Column(
      key: const ValueKey('admin-pc-box'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: const EdgeInsets.only(top: 12),
          semanticContainer: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: header,
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (p == null)
                      Text(
                        l.adminPcNotYet,
                        key: const ValueKey('admin-pc-notyet'),
                        style: text.bodySmall,
                      )
                    else if (p.isStale(nowSec))
                      Text(
                        l.adminDashboardStale,
                        key: const ValueKey('admin-pc-stale'),
                        style: text.bodySmall,
                      )
                    else
                      ..._parts(context, p),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _parts(BuildContext context, AdminPc p) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    String num1(double v) => NumberFormat('#0.#', l.localeName).format(v);
    String speed(double v) => NumberFormat('0.0', l.localeName).format(v);

    List<Widget> head(String name) => [
      if (name != l.adminPcProcessor) const Divider(height: 24),
      Text(name, style: text.titleMedium),
    ];

    Widget small(String value, String semantics) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(value, style: text.bodySmall, semanticsLabel: semantics),
    );

    Widget busyLine(String key, int? busy, String part) {
      if (busy == null) {
        return AdminPcLine(
          key: ValueKey(key),
          label: l.adminPcBusy,
          value: l.adminPcNoReading,
          semantics: l.adminPcA11yNoBusy(part),
        );
      }
      return AdminPcLine(
        key: ValueKey(key),
        label: l.adminPcBusy,
        value: NumberFormat.percentPattern(l.localeName).format(busy / 100),
        fraction: busy / 100,
        semantics: l.adminPcA11yBusy(part, '$busy'),
      );
    }

    Widget heatLine(String key, AdminPcTemp t, String label, String part) {
      final value = t.value;
      if (value == null) {
        return AdminPcLine(
          key: ValueKey(key),
          label: label,
          value: l.adminPcNoReading,
          semantics: l.adminPcA11yNoHeat(part),
        );
      }
      final level = t.level;
      final word = switch (level) {
        AdminPcLevel.warn => l.adminPcWarm,
        AdminPcLevel.high => l.adminPcTooHot,
        _ => null,
      };
      return AdminPcLine(
        key: ValueKey(key),
        label: label,
        value: word == null ? '$value °C' : '$value °C $word',
        level: level,
        // A part without a limit of its own is not called normal.
        semantics: level == null
            ? l.adminPcA11yHeatOnly(part, '$value')
            : l.adminPcA11yHeat(part, '$value', word ?? l.adminPcLevelNormal),
      );
    }

    List<Widget> memoryLine() {
      final used = p.ramUsedGb;
      final total = p.ramTotalGb;
      if (used == null || total == null || total <= 0) {
        return [
          AdminPcLine(
            key: const ValueKey('admin-pc-mem'),
            label: l.adminPcUsed,
            value: l.adminPcNoReading,
            semantics: l.adminPcA11yNoBusy(l.adminPcMemory),
          ),
        ];
      }
      return [
        AdminPcLine(
          key: const ValueKey('admin-pc-mem'),
          label: l.adminPcUsed,
          value: NumberFormat.percentPattern(l.localeName).format(used / total),
          fraction: used / total,
          semantics: l.adminPcA11yMemory('${(100 * used / total).round()}'),
        ),
        small(
          l.adminPcAmount(num1(used), num1(total)),
          l.adminPcA11yAmount(num1(used), num1(total)),
        ),
      ];
    }

    List<Widget> network(AdminPcNet net) {
      final signal = net.cable ? null : net.signal;
      final name = net.cable ? l.adminPcCable : net.name;
      final down = net.down;
      final up = net.up;
      return [
        Semantics(
          label: signal == null ? name : l.adminPcA11yNetwork(name, '$signal'),
          excludeSemantics: true,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(
                name,
                style: text.bodyLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (signal != null)
                Text(l.adminPcSignal('$signal'), style: text.bodyLarge),
            ],
          ),
        ),
        if (down != null && up != null)
          small(
            l.adminPcSpeed(speed(down), speed(up)),
            l.adminPcA11ySpeed(speed(down), speed(up)),
          ),
      ];
    }

    return [
      ...head(l.adminPcProcessor),
      busyLine('admin-pc-cpu-busy', p.cpu, l.adminPcProcessor),
      heatLine(
        'admin-pc-cpu-temp',
        p.cpuTemp,
        l.adminPcHeat,
        l.adminPcProcessor,
      ),
      ...head(l.adminPcMemory),
      ...memoryLine(),
      for (final (i, gpu) in p.gpus.indexed) ...[
        ...head(l.adminPcGraphics(gpu.name)),
        busyLine('admin-pc-gpu$i-busy', gpu.busy, l.adminPcGraphics(gpu.name)),
        heatLine(
          'admin-pc-gpu$i-temp',
          gpu.temp,
          l.adminPcHeat,
          l.adminPcGraphics(gpu.name),
        ),
        if ((gpu.usedGb, gpu.totalGb) case (final used?, final total?))
          small(
            l.adminPcCardMemory(num1(used), num1(total)),
            l.adminPcA11yCardMemory(
              l.adminPcGraphics(gpu.name),
              num1(used),
              num1(total),
            ),
          ),
      ],
      if (p.disks.isNotEmpty) ...[
        ...head(l.adminPcDisks),
        for (final (i, disk) in p.disks.indexed)
          heatLine(
            'admin-pc-disk$i',
            disk.temp,
            disk.size,
            l.adminPcA11yDisk(disk.size),
          ),
      ],
      ...head(l.adminPcNetwork),
      if (p.nets.isEmpty)
        AdminPcLine(
          key: const ValueKey('admin-pc-nonet'),
          label: l.adminPcNoNetwork,
          value: '',
          semantics: l.adminPcNoNetwork,
        )
      else
        for (final (i, net) in p.nets.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          ...network(net),
        ],
    ];
  }
}

/// Colour step of a reading.
enum AdminPcLevel { normal, warn, high }

/// Load bars (processor, graphics, memory), percent: >= 90 high, >= 70 warn, else normal.
AdminPcLevel adminPcLoadLevel(num percent) {
  if (percent >= 90) return AdminPcLevel.high;
  if (percent >= 70) return AdminPcLevel.warn;
  return AdminPcLevel.normal;
}

/// Temperature reading with its warm and hot limits.
final class AdminPcTemp {
  const AdminPcTemp({this.value, this.warm, this.hot});

  final int? value, warm, hot;

  /// Null when there is no value or no limit; otherwise the colour step.
  AdminPcLevel? get level {
    final v = value;
    if (v == null || (warm == null && hot == null)) return null;
    final h = hot;
    final w = warm;
    if (h != null && v >= h) return AdminPcLevel.high;
    if (w != null && v >= w) return AdminPcLevel.warn;
    return AdminPcLevel.normal;
  }
}

/// One graphics card.
final class AdminPcGpu {
  const AdminPcGpu({
    this.name = '',
    this.busy,
    this.usedGb,
    this.totalGb,
    this.temp = const AdminPcTemp(),
  });

  final String name;
  final int? busy;
  final double? usedGb, totalGb;
  final AdminPcTemp temp;
}

/// One disk.
final class AdminPcDisk {
  const AdminPcDisk({this.size = '', this.temp = const AdminPcTemp()});

  final String size;
  final AdminPcTemp temp;
}

/// One connected network.
final class AdminPcNet {
  const AdminPcNet({
    this.cable = false,
    this.name = '',
    this.signal,
    this.down,
    this.up,
  });

  final bool cable;
  final String name;
  final int? signal;
  final double? down, up;
}

/// One status item sent by the computer.
final class AdminPc {
  const AdminPc({
    this.at,
    this.cpu,
    this.cpuTemp = const AdminPcTemp(),
    this.ramUsedGb,
    this.ramTotalGb,
    this.gpus = const <AdminPcGpu>[],
    this.disks = const <AdminPcDisk>[],
    this.nets = const <AdminPcNet>[],
  });

  final int? at;
  final int? cpu;
  final AdminPcTemp cpuTemp;
  final double? ramUsedGb, ramTotalGb;
  final List<AdminPcGpu> gpus;
  final List<AdminPcDisk> disks;
  final List<AdminPcNet> nets;

  /// Reads the fields; wrong types become null or empty lists.
  factory AdminPc.fromFields(Map<String, Object?> f) {
    return AdminPc(
      at: _int(f['at']),
      cpu: _int(f['cpu']),
      cpuTemp: _temp(f['cpu_temp'], f['cpu_warm'], f['cpu_hot']),
      ramUsedGb: _dbl(f['ram_used_gb']),
      ramTotalGb: _dbl(f['ram_total_gb']),
      gpus: [
        for (final m in _maps(f['gpus']))
          AdminPcGpu(
            name: _str(m['name']),
            busy: _int(m['util']),
            usedGb: _dbl(m['used_gb']),
            totalGb: _dbl(m['total_gb']),
            temp: _temp(m['temp'], m['warm'], m['hot']),
          ),
      ],
      disks: [
        for (final m in _maps(f['disks']))
          AdminPcDisk(
            size: _str(m['size']),
            temp: _temp(m['temp'], m['warm'], m['hot']),
          ),
      ],
      nets: [
        for (final m in _maps(f['nets']))
          AdminPcNet(
            cable: m['kind'] == 'Cable',
            name: _str(m['ssid']),
            signal: _int(m['signal']),
            down: _dbl(m['rx_mbps']),
            up: _dbl(m['tx_mbps']),
          ),
      ],
    );
  }

  /// True when the item is older than 5 minutes.
  bool isStale(int nowSec) {
    final a = at;
    return a != null && nowSec - a > 300;
  }
}

num? _num(Object? v) => v is num && v.isFinite ? v : null;

int? _int(Object? v) => _num(v)?.round();

double? _dbl(Object? v) => _num(v)?.toDouble();

String _str(Object? v) => v is String ? v : '';

AdminPcTemp _temp(Object? value, Object? warm, Object? hot) =>
    AdminPcTemp(value: _int(value), warm: _int(warm), hot: _int(hot));

List<Map<Object?, Object?>> _maps(Object? v) {
  final out = <Map<Object?, Object?>>[];
  if (v is List) {
    for (final e in v) {
      if (e is Map<Object?, Object?>) out.add(e);
    }
  }
  return out;
}

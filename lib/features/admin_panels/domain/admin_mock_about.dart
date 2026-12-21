import 'admin_file_entry.dart';

/// Which mock a Talk message or file is about: the phone-to-computer `about` object.
final class AdminMockAbout {
  const AdminMockAbout({required this.mock, required this.name, this.version});

  /// 1..999999
  final int mock;

  /// 1..60 chars, one line
  final String name;

  /// >= 1, null when the entry has no version
  final int? version;

  /// From a mock entry. Null when the mock number is missing or outside 1..999999, or the name is empty after cleaning (whitespace runs become one space, cut to 60 characters). A version below 1 becomes null.
  static AdminMockAbout? fromEntry(AdminFileEntry e) {
    final mock = e.mock;
    if (mock == null || mock < 1 || mock > 999999) return null;
    final raw = e.mockName;
    if (raw == null) return null;
    var name = raw.replaceAll(RegExp(r'[\s\u0000-\u001F]+'), ' ').trim();
    if (name.length > 60) name = name.substring(0, 60).trim();
    if (name.isEmpty) return null;
    final v = e.version;
    return AdminMockAbout(
      mock: mock,
      name: name,
      version: v != null && v >= 1 ? v : null,
    );
  }

  /// The wire form; 'version' is left out when null.
  Map<String, Object?> toJson() => {
    'mock': mock,
    'name': name,
    'version': ?version,
  };

  /// Parses an exported `about` value; never throws. Null unless valid.
  static AdminMockAbout? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final mock = raw['mock'];
    if (mock is! int || mock < 1 || mock > 999999) return null;
    final name = raw['name'];
    if (name is! String) return null;
    final t = name.trim();
    if (t.isEmpty || t.length > 60) return null;
    final v = raw['version'];
    return AdminMockAbout(
      mock: mock,
      name: t,
      version: v is int && v >= 1 ? v : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AdminMockAbout &&
      other.mock == mock &&
      other.name == name &&
      other.version == version;

  @override
  int get hashCode => Object.hash(mock, name, version);
}

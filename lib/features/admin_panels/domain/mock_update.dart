/// The zip work of a live mock update (done in data/). Never throws.
abstract interface class MockUpdater {
  /// True when the full zip at [zipPath] passes every unpack rule.
  Future<bool> checkFull(String zipPath);

  /// Applies the delta zip [deltaZip] (made on top of [base], the sha256 of the
  /// manifest of the current set) to the full zip [currentZip]. Returns the
  /// path of the NEW merged full zip, or null when anything is wrong (the old
  /// version then stays).
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  });
}

/// The default until main sets the real one: full zips pass, deltas fail.
final class NoMockUpdater implements MockUpdater {
  const NoMockUpdater();

  @override
  Future<bool> checkFull(String zipPath) async => true;

  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async => null;
}

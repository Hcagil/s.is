// test/support/saved_admin_file_store.dart
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sis/features/admin_panels/data/secure_admin_file_store.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';

/// The file list as the phone really keeps it: written as text by the real store,
/// so only what is written comes back.
class SavedAdminFileStore implements AdminFileStore {
  SavedAdminFileStore() {
    // Ensure the secure storage starts empty for each test.
    FlutterSecureStorage.setMockInitialValues({});
  }

  @override
  Future<List<AdminFileEntry>> load() async {
    final store = SecureAdminFileStore();
    return store.load();
  }

  @override
  Future<void> save(List<AdminFileEntry> entries) async {
    final store = SecureAdminFileStore();
    await store.save(entries);
  }

  @override
  Future<void> clear() async {
    final store = SecureAdminFileStore();
    await store.clear();
  }
}

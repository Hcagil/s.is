import '../domain/admin_panels_repository.dart';

/// The cloud side of the switching repository: the panels plus re-reading the sealed direct door.
abstract interface class AdminCloudRepository implements AdminPanelsRepository {
  /// Reads the sealed direct door from the cloud into the key store (at most every 10 minutes unless [force]). Never throws.
  Future<void> refreshEndpoint({bool force = false});
}

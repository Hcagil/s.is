import 'package:supabase_flutter/supabase_flutter.dart';

extension SameSender on SupabaseClient {
  /// For requests whose sender the server takes from the sign-in: renews an expired sign-in first
  /// and tells whether the same person is still signed in after that wait.
  /// The request itself then no longer waits for a renewal.
  /// Throws a retryable error when the renewal failed, so the message waits.
  Future<bool> stillSameSender() async {
    final before = auth.currentUser?.id;
    final beforeToken = auth.currentSession?.accessToken;
    final session = await auth.getSession();
    if (auth.currentUser?.id != before) {
      return false;
    }
    // On phones with clocks far ahead, a freshly renewed session also reports isExpired == true.
    if (session != null &&
        session.isExpired &&
        session.accessToken == beforeToken) {
      throw AuthRetryableFetchException();
    }
    return true;
  }
}

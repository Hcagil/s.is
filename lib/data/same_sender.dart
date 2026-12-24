import 'package:supabase_flutter/supabase_flutter.dart';

extension SameSender on SupabaseClient {
  /// For requests whose sender the server takes from the sign-in: renews an expired sign-in first
  /// and tells whether the same person is still signed in after that wait.
  /// The request itself then no longer waits for a renewal.
  Future<bool> stillSameSender() async {
    final before = auth.currentUser?.id;
    await auth.getSession();
    return auth.currentUser?.id == before;
  }
}

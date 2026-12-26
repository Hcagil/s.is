import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/data/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/google_sign_in_stand_ins.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GoTrueStandIn gotrue;
  late SupabaseClient client;
  setUp(() {
    gotrue = GoTrueStandIn();
    client = SupabaseClient(
      'http://supabase.test',
      'publishable-key',
      httpClient: gotrue.client,
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
    );
  });
  tearDown(() => client.dispose());

  // Only one platform: Android (ios: false)
  group('Android', () {
    late FakeGooglePlatform google;
    late SupabaseAuthRepository repo;
    setUp(() {
      google = FakeGooglePlatform(ios: false);
      GoogleSignInPlatform.instance = google;
      repo = SupabaseAuthRepository(
        client,
        GoogleSignIn.instance,
        googleWebClientId: googleWebClient,
        useNonce: false,
      );
    });

    test('two starts at the same time become one', () async {
      final a = repo.ensureGoogleReady();
      final b = repo.ensureGoogleReady();
      await Future.wait([a, b]);
      expect(google.inits, hasLength(1));
    });

    test('a later start does nothing', () async {
      await repo.ensureGoogleReady();
      await repo.ensureGoogleReady();
      expect(google.inits, hasLength(1));
    });

    test('after a failed start the next try starts again and works', () async {
      google.initError = Exception('no play services');
      await expectLater(repo.ensureGoogleReady(), throwsA(anything));
      google.initError = null;
      await repo.ensureGoogleReady();
      expect(google.inits, hasLength(2));
      final result = await repo.signInWithGoogle();
      expect(result, isA<Ok<void>>());
      expect(google.inits, hasLength(2));
    });

    test(
      'two starts that fail both report it, and the next one works',
      () async {
        google.initError = Exception('no play services');
        final a = repo.ensureGoogleReady();
        final b = repo.ensureGoogleReady();
        final first = expectLater(a, throwsA(anything));
        final second = expectLater(b, throwsA(anything));
        await first;
        await second;
        expect(google.inits, hasLength(1));
        google.initError = null;
        await repo.ensureGoogleReady();
        expect(google.inits, hasLength(2));
      },
    );

    test('sign-in while a start is running joins it', () async {
      final a = repo.ensureGoogleReady();
      final s = repo.signInWithGoogle();
      await a;
      final result = await s;
      expect(result, isA<Ok<void>>());
      expect(google.inits, hasLength(1));
      expect(gotrue.grants.single['access_token'], isNull);
    });
  });
}

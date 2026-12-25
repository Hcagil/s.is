import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/data/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/google_sign_in_stand_ins.dart';

class RecordingGooglePlatform extends FakeGooglePlatform {
  RecordingGooglePlatform({required super.ios});
  final hints = <List<String>>[];
  @override
  Future<AuthenticationResults> authenticate(AuthenticateParameters params) {
    hints.add(params.scopeHint);
    return super.authenticate(params);
  }
}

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

  for (final ios in [false, true]) {
    final platformName = ios ? 'iPhone' : 'Android';
    group(platformName, () {
      late RecordingGooglePlatform google;
      late SupabaseAuthRepository repo;
      setUp(() {
        google = RecordingGooglePlatform(ios: ios);
        GoogleSignInPlatform.instance = google;
        repo = SupabaseAuthRepository(
          client,
          GoogleSignIn.instance,
          googleWebClientId: googleWebClient,
          useNonce: ios,
        );
      });

      test('the id_token request carries no access token', () async {
        final result = await repo.signInWithGoogle();
        expect(result, isA<Ok<void>>());
        expect(gotrue.grants, hasLength(1));
        final grant = gotrue.grants.single;
        expect(grant['access_token'], isNull);
        expect(grant['id_token'], isA<String>());
        expect((grant['id_token'] as String).isNotEmpty, isTrue);
        expect(grant['provider'], equals('google'));
      });

      test('no client or server authorization call is made', () async {
        await repo.signInWithGoogle();
        expect(google.scopeCalls, equals(0));
        expect(google.authenticateCalls, equals(1));
      });

      test('authenticate gets an empty scope hint', () async {
        await repo.signInWithGoogle();
        expect(google.hints, hasLength(1));
        expect(google.hints.single, isEmpty);
      });

      test('no Google access token anywhere in what is sent', () async {
        await repo.signInWithGoogle();
        final grantJson = jsonEncode(gotrue.grants.single);
        expect(grantJson.contains('ya29'), isFalse);
        final othersJson = gotrue.otherBodies.join();
        expect(othersJson.contains('ya29'), isFalse);
      });
    });
  }
}

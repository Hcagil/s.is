import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/notifications/data/local_push_display.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  Future<String?> list() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('sis.private_chats');
  }

  Future<void> signedInWithList() async {
    await LocalPushDisplay.forUser('member-a');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sis.private_chats', '["c1"]');
  }

  test('sign-out wipes the list of private chats', () async {
    await signedInWithList();
    await LocalPushDisplay.forUser(null);
    expect(await list(), anyOf(isNull, '[]'));
  });

  test('another member signing in does not inherit the list', () async {
    await signedInWithList();
    await LocalPushDisplay.forUser('member-b');
    expect(await list(), anyOf(isNull, '[]'));
  });

  test('control - the same member again keeps the list', () async {
    await signedInWithList();
    await LocalPushDisplay.forUser('member-a');
    expect(await list(), '["c1"]');
    expect(await LocalPushDisplay.currentOwner(), 'member-a');
  });
}

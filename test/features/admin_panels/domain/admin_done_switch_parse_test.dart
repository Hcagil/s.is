import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_models.dart';
import 'package:sis/features/admin_panels/domain/admin_dashboard.dart';

void main() {
  group('AdminConversation.fromFields', () {
    const base = {
      'id': 'c1',
      'topic': 'T',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
    };

    test('done_at 500 => isDone true and doneAt 500', () {
      final map = Map<String, Object?>.from(base)..['done_at'] = 500;
      final conv = AdminConversation.fromFields(map);
      expect(conv.isDone, isTrue);
      expect(conv.doneAt, 500);
    });

    test('done_at 0 => isDone false', () {
      final map = Map<String, Object?>.from(base)..['done_at'] = 0;
      final conv = AdminConversation.fromFields(map);
      expect(conv.isDone, isFalse);
      expect(conv.doneAt, 0);
    });

    test('done_at missing => doneAt 0 and isDone false', () {
      final conv = AdminConversation.fromFields(base);
      expect(conv.isDone, isFalse);
      expect(conv.doneAt, 0);
    });

    test('done_at string => 0/not done', () {
      final map = Map<String, Object?>.from(base)..['done_at'] = 'x';
      final conv = AdminConversation.fromFields(map);
      expect(conv.isDone, isFalse);
      expect(conv.doneAt, 0);
    });

    test('done_at negative => not done', () {
      final map = Map<String, Object?>.from(base)..['done_at'] = -5;
      final conv = AdminConversation.fromFields(map);
      expect(conv.isDone, isFalse);
    });

    test('done_at 500 and pinned_at 100 => isDone and isPinned true', () {
      final map = Map<String, Object?>.from(base)
        ..['done_at'] = 500
        ..['pinned_at'] = 100;
      final conv = AdminConversation.fromFields(map);
      expect(conv.isDone, isTrue);
      expect(conv.isPinned, isTrue);
    });
  });

  group('AdminDashboard.fromFields', () {
    const base = {'working': [], 'sessions': []};

    test('focus mode normal maps to "normal"', () {
      final map = Map<String, Object?>.from(base)
        ..['focus'] = {'mode': 'normal'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, 'normal');
    });

    test('focus mode focus maps to "focus"', () {
      final map = Map<String, Object?>.from(base)
        ..['focus'] = {'mode': 'focus'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, 'focus');
    });

    test('focus mode ultra maps to "ultra"', () {
      final map = Map<String, Object?>.from(base)
        ..['focus'] = {'mode': 'ultra'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, 'ultra');
    });

    test('focus mode weird => null', () {
      final map = Map<String, Object?>.from(base)
        ..['focus'] = {'mode': 'weird'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, isNull);
    });

    test('focus not a map => null', () {
      final map = Map<String, Object?>.from(base)..['focus'] = 'focus';
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, isNull);
    });

    test('eco on => true', () {
      final map = Map<String, Object?>.from(base)..['eco'] = {'mode': 'on'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.ecoOn, isTrue);
    });

    test('eco off => false', () {
      final map = Map<String, Object?>.from(base)..['eco'] = {'mode': 'off'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.ecoOn, isFalse);
    });

    test('eco mode x => null', () {
      final map = Map<String, Object?>.from(base)..['eco'] = {'mode': 'x'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.ecoOn, isNull);
    });

    test('eco not a map => null', () {
      final map = Map<String, Object?>.from(base)..['eco'] = 'on';
      final dash = AdminDashboard.fromFields(map);
      expect(dash.ecoOn, isNull);
    });

    test('both missing => both null', () {
      final dash = AdminDashboard.fromFields({});
      expect(dash.focusMode, isNull);
      expect(dash.ecoOn, isNull);
    });

    test('focus ultra and eco on independent', () {
      final map = Map<String, Object?>.from(base)
        ..['focus'] = {'mode': 'ultra'}
        ..['eco'] = {'mode': 'on'};
      final dash = AdminDashboard.fromFields(map);
      expect(dash.focusMode, 'ultra');
      expect(dash.ecoOn, isTrue);
    });
  });
}

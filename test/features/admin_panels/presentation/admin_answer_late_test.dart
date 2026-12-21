import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/presentation/admin_answer_status.dart';
import 'package:sis/l10n/app_localizations.dart';

/// Helper to build the widget under test inside a MaterialApp with the
/// required providers and theme.
Future<void> _pump(
  WidgetTester tester,
  AdminAnswer answer,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: AdminAnswerStatusLine(answer: answer)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Builds an [AdminAnswer] with the given status and optional code.
AdminAnswer ans(
  AdminAnswerStatus status, {
  AdminAnswerCode? code,
  String kind = 'talk',
  String? conv = 'c:1',
}) {
  final message = <String, Object?>{
    'answer_id': 'a1',
    'kind': kind,
    'text': 'hello',
  };
  if (conv != null) message['conv'] = conv;
  return AdminAnswer(
    epoch: 1,
    upSeq: 1,
    message: message,
    sentAt: DateTime(2026),
    status: status,
    code: code,
  );
}

void main() {
  group('AdminAnswerStatusLine late result', () {
    late ProviderContainer container;
    late FakeAdminRepository repo;

    setUp(() {
      repo = FakeAdminRepository();
      container = ProviderContainer(
        overrides: [
          adminPanelsRepositoryProvider.overrideWithValue(repo),
          adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
          adminSnapshotStoreProvider.overrideWithValue(
            FakeAdminSnapshotStore(),
          ),
        ],
      );
    });

    tearDown(() => container.dispose());

    test('late result parses as a failed badRequest', () {
      final raw = [
        {'up_seq': 44, 'epoch': 1, 'ok': false, 'code': 'late'},
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(1));
      final r = results.first;
      expect(r.ok, isFalse);
      expect(r.code, AdminAnswerCode.badRequest);
    });

    testWidgets('late result shows the generic reason and retry', (
      tester,
    ) async {
      final raw = [
        {'up_seq': 44, 'epoch': 1, 'ok': false, 'code': 'late'},
      ];
      final code = parseAnswerResults(raw).first.code;
      final a = ans(AdminAnswerStatus.notSent, code: code);
      await _pump(tester, a, container);
      final l = AppLocalizations.of(
        tester.element(find.byType(AdminAnswerStatusLine)),
      );
      expect(find.text(l.adminAnswerNotSent), findsOneWidget);
      expect(find.text(l.adminReasonGeneric), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-answer-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-answer-new-conv')), findsNothing);
    });
  });
}

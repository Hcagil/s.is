import 'package:sis/features/chat/data/store/drift_message_store.dart';

/// Puts one row in every table that is still empty, so an upgrade has rows of every kind to keep.
Future<void> fillEmptyTables(DriftMessageStore s, Iterable<String> names) =>
    s.run<void>(null, (db) async {
      for (final t in names) {
        if ((await db.customSelect('SELECT 1 FROM "$t" LIMIT 1').get())
            .isNotEmpty) {
          continue;
        }
        final cols = await db.customSelect('PRAGMA table_info("$t")').get();
        final values = [
          for (final c in cols)
            c.read<String>('type').toUpperCase().contains('INT')
                ? '1'
                : c.read<String>('type').toUpperCase().contains('BLOB')
                ? "x'01'"
                : "'fill'",
        ];
        await db.customStatement(
          'INSERT OR IGNORE INTO "$t" VALUES (${values.join(',')})',
        );
      }
    }, write: true);

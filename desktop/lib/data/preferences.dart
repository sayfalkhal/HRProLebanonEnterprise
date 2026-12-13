import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// Only non-sensitive, device-level presentation preferences are kept here.
class Preferences extends GeneratedDatabase {
  Preferences(super.executor);

  factory Preferences.open() => Preferences(
    LazyDatabase(() async {
      const developmentDirectory = String.fromEnvironment(
        'HRPRO_PREFERENCES_DIRECTORY',
      );
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (developmentDirectory.isEmpty &&
          (localAppData == null || localAppData.isEmpty)) {
        throw StateError(
          'Windows local application data directory is unavailable',
        );
      }
      final directory = developmentDirectory.isEmpty
          ? Directory('$localAppData${Platform.pathSeparator}HR Pro Lebanon')
          : Directory(developmentDirectory);
      await directory.create(recursive: true);
      final file = File(
        '${directory.path}${Platform.pathSeparator}presentation.sqlite',
      );
      return NativeDatabase.createInBackground(file);
    }),
  );

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => customStatement(
      'CREATE TABLE preference (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    ),
  );

  Future<String?> read(String key) async {
    final row = await customSelect(
      'SELECT value FROM preference WHERE key=?',
      variables: [Variable<String>(key)],
    ).getSingleOrNull();
    return row?.read<String>('value');
  }

  Future<void> write(String key, String value) => customStatement(
    'INSERT INTO preference(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );
}

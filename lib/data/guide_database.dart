import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/dilify_models.dart';

/// Base de datos local SQLite (equivalente a Room en Android).
///
/// - [GuideDatabase] abre la base y define el esquema y sus migraciones.
/// - [GuideDao] contiene las consultas (como un @Dao de Room).
class GuideDatabase {
  GuideDatabase._();
  static final GuideDatabase instance = GuideDatabase._();

  static const String _fileName = 'dilify.db';
  static const int _version = 1;

  static const String tableGuides = 'saved_guides';

  Database? _db;

  Future<Database> get database async {
    final existing = _db;
    if (existing != null) return existing;
    final dir = await getDatabasesPath();
    final opened = await openDatabase(
      '$dir/$_fileName',
      version: _version,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $tableGuides (
            id TEXT PRIMARY KEY,
            owner_uid TEXT NOT NULL,
            device_name TEXT NOT NULL,
            category TEXT NOT NULL,
            icon_code_point INTEGER NOT NULL,
            saved_at INTEGER NOT NULL,
            usage_count INTEGER NOT NULL,
            task_json TEXT NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_guides_owner ON $tableGuides (owner_uid)',
        );
      },
      // Cuando cambies el esquema: sube _version y agrega aquí el ALTER TABLE.
      onUpgrade: (db, oldVersion, newVersion) async {},
    );
    _db = opened;
    return opened;
  }
}

class GuideDao {
  GuideDao({GuideDatabase? database})
      : _database = database ?? GuideDatabase.instance;

  final GuideDatabase _database;

  Future<List<SavedOfflineGuide>> getByOwner(String ownerUid) async {
    final db = await _database.database;
    final rows = await db.query(
      GuideDatabase.tableGuides,
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'saved_at DESC',
    );
    return rows.map(_fromRow).toList();
  }

  Future<int> countByOwner(String ownerUid) async {
    final db = await _database.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM ${GuideDatabase.tableGuides} '
      'WHERE owner_uid = ?',
      [ownerUid],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Reemplaza todas las guías de un usuario en una sola transacción.
  Future<void> replaceAllForOwner(
    String ownerUid,
    List<SavedOfflineGuide> guides,
  ) async {
    final db = await _database.database;
    await db.transaction((txn) async {
      await txn.delete(
        GuideDatabase.tableGuides,
        where: 'owner_uid = ?',
        whereArgs: [ownerUid],
      );
      final batch = txn.batch();
      for (final guide in guides) {
        batch.insert(
          GuideDatabase.tableGuides,
          _toRow(guide, ownerUid),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteByOwner(String ownerUid) async {
    final db = await _database.database;
    await db.delete(
      GuideDatabase.tableGuides,
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
    );
  }

  static Map<String, Object?> _toRow(SavedOfflineGuide g, String ownerUid) => {
        'id': g.id,
        'owner_uid': ownerUid,
        'device_name': g.deviceName,
        'category': g.category,
        'icon_code_point': g.iconCodePoint,
        'saved_at': g.savedAt.millisecondsSinceEpoch,
        'usage_count': g.usageCount,
        'task_json': jsonEncode(g.task.toJson()),
      };

  static SavedOfflineGuide _fromRow(Map<String, Object?> row) {
    return SavedOfflineGuide(
      id: row['id'] as String,
      ownerUid: row['owner_uid'] as String,
      deviceName: row['device_name'] as String,
      category: row['category'] as String,
      iconCodePoint: row['icon_code_point'] as int,
      task: DeviceTaskOption.fromJson(
        jsonDecode(row['task_json'] as String) as Map<String, dynamic>,
      ),
      savedAt: DateTime.fromMillisecondsSinceEpoch(row['saved_at'] as int),
      usageCount: row['usage_count'] as int,
    );
  }
}

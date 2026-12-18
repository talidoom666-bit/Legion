import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

const device = MethodChannel('legion/device');
typedef Data = Map<String, dynamic>;
Data readData(String? json) => json == null
    ? <String, dynamic>{}
    : Map<String, dynamic>.from(jsonDecode(json) as Map);
List<Data> records(Object? a) =>
    (a as List? ?? []).map((x) => Map<String, dynamic>.from(x as Map)).toList();

class LocalStore {
  LocalStore({this.factory, this.databasePath});
  final DatabaseFactory? factory;
  final String? databasePath;
  late final Database db;
  Future<Data> open() async {
    final driver = factory ?? databaseFactory;
    db = await driver.openDatabase(
      databasePath ?? '${await driver.getDatabasesPath()}/legion.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE prefs (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE messages (seq INTEGER PRIMARY KEY AUTOINCREMENT, chat TEXT NOT NULL, payload TEXT NOT NULL)',
          );
          await db.execute('CREATE INDEX by_chat ON messages(chat, seq)');
        },
      ),
    );
    final rows = await db.query('prefs', where: 'id=1', limit: 1);
    return readData(rows.isEmpty ? null : rows.first['payload'] as String);
  }

  Future<void> save(Data state) async {
    await db.insert('prefs', {
      'id': 1,
      'payload': jsonEncode(state),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Data> add(String chat, Data message) async {
    final seq = await db.insert('messages', {
      'chat': chat,
      'payload': jsonEncode(message),
    });
    return {...message, 'seq': seq};
  }

  Future<List<Data>> history(
    String chat, {
    int? before,
    int? limit = 100,
  }) async {
    final rows = await db.query(
      'messages',
      where: before == null ? 'chat=?' : 'chat=? AND seq<?',
      whereArgs: [chat, if (before != null) before],
      orderBy: 'seq DESC',
      limit: limit,
    );
    return rows.reversed
        .map((r) => {...readData(r['payload'] as String), 'seq': r['seq']})
        .toList();
  }

  Future<void> removeChat(String id, Data state) async {
    await db.transaction((tx) async {
      await tx.delete('messages', where: 'chat=?', whereArgs: [id]);
      await tx.insert('prefs', {
        'id': 1,
        'payload': jsonEncode(state),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}

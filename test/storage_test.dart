import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:legion/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'SQLite reopens history and profile, pages and deletes only one chat',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('legion_sqlite');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/data.db';
      var db = LocalStore(factory: databaseFactoryFfi, databasePath: path);
      expect(await db.open(), isEmpty);
      await db.save({
        'cards': [
          {'text': 'локальный текст'},
        ],
        'chats': ['a', 'b'],
      });
      await db.add('a', {'text': 'раньше'});
      final newer = await db.add('a', {'text': 'позже'});
      await db.add('b', {'text': 'другая комната'});
      await db.db.close();
      db = LocalStore(factory: databaseFactoryFfi, databasePath: path);
      expect((await db.open())['cards'], [
        {'text': 'локальный текст'},
      ]);
      expect((await db.history('a', limit: 1)).single['text'], 'позже');
      expect(
        (await db.history('a', before: newer['seq'] as int)).single['text'],
        'раньше',
      );
      await db.removeChat('a', {
        'chats': ['b'],
      });
      expect(await db.history('a'), isEmpty);
      expect((await db.history('b')).single['text'], 'другая комната');
      await db.db.close();
    },
  );
}

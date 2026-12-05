import 'dart:io';

import 'package:escom_perdidos/data/local/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'v2 pasa a v3: borra reportes y credenciales locales, conserva avatar',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('encuentralo-db-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/legacy.db';

      // Esquema v2 heredado, con cuentas locales y reportes.
      final legacy = await databaseFactoryFfi.openDatabase(path);
      await legacy.execute('''
      CREATE TABLE users (id TEXT PRIMARY KEY, name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE, provider TEXT NOT NULL,
        password_hash TEXT, password_salt TEXT, avatar_path TEXT,
        created_at INTEGER NOT NULL)''');
      await legacy.execute('''
      CREATE TABLE reports (id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE)''');
      await legacy.execute('''
      CREATE TABLE weather_cache (id INTEGER PRIMARY KEY,
        temperature REAL NOT NULL, weather_code INTEGER NOT NULL,
        precipitation_probability INTEGER NOT NULL,
        fetched_at INTEGER NOT NULL)''');
      await legacy.insert('users', {
        'id': 'u1',
        'name': 'Ana',
        'email': 'ana@example.org',
        'provider': 'local',
        'password_hash': 'hash',
        'password_salt': 'sal',
        'avatar_path': '/avatar.jpg',
        'created_at': 0,
      });
      await legacy.insert('reports', {'id': 'r1', 'user_id': 'u1'});
      await legacy.setVersion(2);
      await legacy.close();

      final upgraded = AppDatabase(factory: databaseFactoryFfi, path: path);
      addTearDown(upgraded.close);
      final db = await upgraded.database;
      final tables = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%' ORDER BY name",
      )).map((r) => r['name']);
      expect(tables, ['users', 'weather_cache']);
      expect(await db.query('users'), [
        {'id': 'u1', 'avatar_path': '/avatar.jpg'},
      ]);
    },
  );
}

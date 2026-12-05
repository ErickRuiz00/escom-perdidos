import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Caché SQLite del dispositivo: ruta local del avatar y último clima.
/// Los hallazgos, perfiles y credenciales viven en Supabase.
class AppDatabase {
  AppDatabase({DatabaseFactory? factory, String? path})
    : _factory = factory ?? databaseFactory,
      _path = path;

  static const _name = 'escom_perdidos.db';
  static const _version = 3;

  final DatabaseFactory _factory;
  final String? _path;
  Database? _db;

  Future<Database> get database async => _db ??= await _open();

  Future<Database> _open() async {
    final path = _path ?? p.join(await _factory.getDatabasesPath(), _name);
    return _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _version,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: _onCreate,
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 3) await _dropLegacyTables(db);
        },
      ),
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    final batch = db.batch();
    _createUsers(batch);
    _createWeatherCache(batch);
    await batch.commit(noResult: true);
  }

  static void _createUsers(Batch batch) => batch.execute('''
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        avatar_path TEXT
      )
    ''');

  static void _createWeatherCache(Batch batch) => batch.execute('''
      CREATE TABLE IF NOT EXISTS weather_cache (
        id INTEGER PRIMARY KEY,
        temperature REAL NOT NULL,
        weather_code INTEGER NOT NULL,
        precipitation_probability INTEGER NOT NULL,
        fetched_at INTEGER NOT NULL
      )
    ''');

  /// v1/v2 guardaban cuentas locales (hash y sal de contraseña) y reportes
  /// locales. Solo se conserva la ruta del avatar de cada cuenta.
  static Future<void> _dropLegacyTables(Database db) async {
    final batch = db.batch();
    batch.execute('DROP TABLE IF EXISTS reports');
    batch.execute('ALTER TABLE users RENAME TO users_legacy');
    _createUsers(batch);
    batch.execute(
      'INSERT INTO users (id, avatar_path) '
      'SELECT id, avatar_path FROM users_legacy',
    );
    batch.execute('DROP TABLE users_legacy');
    _createWeatherCache(batch);
    await batch.commit(noResult: true);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

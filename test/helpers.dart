import 'package:escom_perdidos/data/local/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Base de datos SQLite en memoria para pruebas (no toca el dispositivo).
AppDatabase memoryDatabase() {
  sqfliteFfiInit();
  return AppDatabase(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
}

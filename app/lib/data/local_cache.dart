// Caché local (sqflite): guarda el último estado conocido para que la app
// muestre datos aunque el teléfono se quede sin señal en la huerta.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
// En Android/iOS la implementación viene del plugin sqflite.
// ignore: unnecessary_import
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class LocalCache {
  LocalCache._(this._db);
  final Database? _db;

  /// Caché que no guarda nada (pruebas / si la base no se pudo abrir).
  static final memory = _MemoryCache();

  static Future<LocalCache> open() async {
    // En el navegador no hay sqflite: se usa la caché en memoria.
    if (kIsWeb) return memory;
    try {
      if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux) {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      }
      final db = await openDatabase(
        p.join(await getDatabasesPath(), 'huerta_cache.db'),
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE cache (clave TEXT PRIMARY KEY, valor TEXT NOT NULL, guardado INTEGER NOT NULL)',
        ),
      );
      return LocalCache._(db);
    } catch (_) {
      return memory;
    }
  }

  Future<void> put(String key, Object value) async {
    await _db?.insert('cache', {
      'clave': key,
      'valor': jsonEncode(value),
      'guardado': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<dynamic> get(String key) async {
    final rows =
        await _db?.query('cache', where: 'clave = ?', whereArgs: [key]) ??
        const [];
    return rows.isEmpty ? null : jsonDecode(rows.first['valor'] as String);
  }

  Future<void> clear() async => _db?.delete('cache');
}

class _MemoryCache extends LocalCache {
  _MemoryCache() : super._(null);
  final _m = <String, String>{};
  @override
  Future<void> put(String key, Object value) async =>
      _m[key] = jsonEncode(value);
  @override
  Future<dynamic> get(String key) async =>
      _m[key] == null ? null : jsonDecode(_m[key]!);
  @override
  Future<void> clear() async => _m.clear();
}

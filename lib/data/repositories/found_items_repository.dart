import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/constants/escom.dart';
import '../../core/errors/app_exception.dart';
import '../../core/utils/validators.dart';
import '../models/publication_photo.dart';
import '../models/report_filter.dart';
import '../models/report.dart';
import '../services/supabase_service.dart';

/// Única fuente del catálogo compartido. No consulta ni importa SQLite.
class FoundItemsRepository {
  FoundItemsRepository(this._supabase);
  final SupabaseService _supabase;
  static const bucket = 'found-item-photos';
  static const columns =
      'id,finder_id,title,category,description,found_on,zone,custody,status,photo_path,prefecture_at,created_at,updated_at';
  sb.SupabaseClient get _client => _supabase.client;
  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const AuthException(
        'Inicia sesión para consultar los hallazgos.',
      ));

  static const pageSize = 20;

  /// Una página del catálogo activo con la búsqueda y filtros en el servidor.
  /// [after] es la última publicación de la página anterior (cursor): las
  /// publicaciones nuevas no desplazan ni duplican las páginas siguientes.
  Future<List<Report>> fetchCatalog(
    ReportFilter filter, {
    Report? after,
    int limit = pageSize,
  }) => _guard(() async {
    final uid = _userId;
    var query = _client
        .from('found_items')
        .select(columns)
        .eq('status', 'active');
    for (final word in filter.words) {
      query = query.ilike('search_text', '%${_escapeLike(word)}%');
    }
    if (filter.category != null) {
      query = query.eq('category', filter.category!.name);
    }
    if (filter.location != null) query = query.eq('zone', filter.location!);
    if (filter.foundFrom != null) {
      query = query.gte('found_on', _day(filter.foundFrom!));
    }
    if (filter.foundTo != null) {
      query = query.lte('found_on', _day(filter.foundTo!));
    }
    final (column, ascending) = switch (filter.sort) {
      ReportSort.newest => ('created_at', false),
      ReportSort.oldest => ('created_at', true),
      ReportSort.eventDate => ('found_on', false),
      ReportSort.title => ('title', true),
    };
    if (after != null) {
      final value = _quote(switch (filter.sort) {
        ReportSort.newest ||
        ReportSort.oldest => after.createdAt.toUtc().toIso8601String(),
        ReportSort.eventDate => _day(after.eventDate),
        ReportSort.title => after.title,
      });
      final op = ascending ? 'gt' : 'lt';
      query = query.or(
        '$column.$op.$value,and($column.eq.$value,id.gt.${after.id})',
      );
    }
    final rows = await query
        .order(column, ascending: ascending)
        .order('id', ascending: true) // Desempate del cursor: id.gt.
        .limit(limit);
    _assertSessionUser(uid);
    return rows.map(Report.fromRemote).toList();
  });

  /// Publicaciones propias (activas, retiradas y devueltas).
  Future<List<Report>> fetchMine() => _guard(() async {
    final uid = _userId;
    final result = <String, Report>{};
    const pageSize = 200;
    for (var offset = 0; ; offset += pageSize) {
      final rows = await _client
          .from('found_items')
          .select(columns)
          .eq('finder_id', uid)
          .order('created_at', ascending: false)
          .order('id')
          .range(offset, offset + pageSize - 1);
      for (final row in rows) {
        final report = Report.fromRemote(row);
        result[report.id] = report;
      }
      if (rows.length < pageSize) break;
    }
    _assertSessionUser(uid);
    return result.values.toList();
  });

  static String _day(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  /// `%`, `_` y la barra invertida son comodines de ilike: se buscan literalmente.
  static String _escapeLike(String word) =>
      word.replaceAllMapped(RegExp(r'[%_\\]'), (m) => '\\${m[0]}');

  /// Valor entre comillas para un filtro `or` de PostgREST (comas, puntos,
  /// dos puntos y paréntesis son reservados).
  static String _quote(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  Future<Report?> findById(String id) => _guard(() async {
    final uid = _userId;
    final row = await _client
        .from('found_items')
        .select(columns)
        .eq('id', id)
        .maybeSingle();
    _assertSessionUser(uid);
    return row == null ? null : Report.fromRemote(row);
  });

  void _assertSessionUser(String uid) {
    if (_userId != uid) {
      throw const AuthException('La sesión cambió. Abre de nuevo la pantalla.');
    }
  }

  static void validate(Report report) {
    final error =
        Validators.title(report.title) ??
        Validators.description(report.description);
    if (error != null) throw AppException(error);
    if (report.type != ReportType.found ||
        report.custody == null ||
        !Escom.locations.contains(report.location)) {
      throw const AppException(
        'Revisa el tipo de hallazgo, la zona y su custodia.',
      );
    }
    final date = DateTime(
      report.eventDate.year,
      report.eventDate.month,
      report.eventDate.day,
    );
    final now = DateTime.now();
    if (date.isBefore(DateTime(2020)) ||
        date.isAfter(DateTime(now.year, now.month, now.day))) {
      throw const AppException('La fecha debe estar entre 2020 y hoy.');
    }
  }

  void _assertOwner(Report report) {
    if (report.userId != _userId || !report.isActive) {
      throw const PermissionException(
        'Solo puedes modificar tus publicaciones disponibles.',
      );
    }
    validate(report);
  }

  bool _matches(Report record, Map<String, dynamic> payload) {
    final remote = record.toRemote();
    return payload.entries.every(
      (e) => e.key == 'id'
          ? record.id == e.value
          : e.key == 'finder_id'
          ? record.userId == e.value
          : remote[e.key] == e.value,
    );
  }

  Future<String?> _upload(Report report, PublicationPhoto? photo) async {
    _assertOwner(report);
    if (photo == null) return report.photoObjectPath;
    final path = photo.objectPath(report.userId, report.id);
    try {
      await _client.storage
          .from(bucket)
          .uploadBinary(
            path,
            photo.bytes,
            fileOptions: sb.FileOptions(
              contentType: photo.mimeType,
              upsert: false,
              cacheControl: '120',
            ),
          );
    } on sb.StorageException catch (error) {
      // Una repetición del mismo contenido utiliza exactamente la misma ruta.
      if (error.statusCode != '409' && error.error != 'Duplicate') rethrow;
    }
    return path;
  }

  Future<void> _cleanup(String? path) async {
    final uid = _client.auth.currentUser?.id;
    if (path == null || uid == null || !path.startsWith('$uid/')) return;
    try {
      await _client.storage.from(bucket).remove([path]);
    } catch (_) {
      /* El borrado nunca convierte una publicación confirmada en error. */
    }
  }

  final _purged = <String>{};

  /// Borra las fotos de publicaciones propias retiradas o devueltas en los
  /// últimos 30 días. La BD desvincula `photo_path` al cambiar el estado (una
  /// devolución la confirma el servidor), pero Storage no se borra desde SQL.
  Future<void> purgeInactivePhotos(Iterable<Report> mine) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    final since = DateTime.now().subtract(const Duration(days: 30));
    for (final r in mine) {
      if (r.isActive || r.userId != uid || r.updatedAt.isBefore(since)) {
        continue;
      }
      if (!_purged.add(r.id)) continue;
      final folder = '$uid/${r.id}';
      try {
        final files = await _client.storage.from(bucket).list(path: folder);
        if (files.isNotEmpty) {
          await _client.storage.from(bucket).remove([
            for (final f in files) '$folder/${f.name}',
          ]);
        }
      } catch (_) {
        _purged.remove(r.id); // Se reintenta en la siguiente carga.
      }
    }
  }

  Future<Report> create(Report report) => _guard(() async {
    _assertOwner(report);
    final photo = report.photoPath == null
        ? null
        : await PublicationPhoto.read(report.photoPath!);
    final desiredPath =
        photo?.objectPath(report.userId, report.id) ?? report.photoObjectPath;
    final payload = {
      ...report.toRemote(),
      'id': report.id,
      'finder_id': report.userId,
      'photo_path': desiredPath,
    };
    final existing = await findById(report.id);
    if (existing != null) {
      if (existing.userId == _userId &&
          existing.isActive &&
          _matches(existing, payload)) {
        return existing;
      }
      throw const AppException(
        'Este hallazgo ya existe con otros datos. Abre su detalle antes de editarlo.',
      );
    }
    await _upload(report, photo);
    try {
      _assertOwner(report);
      final row = await _client
          .from('found_items')
          .insert(payload)
          .select(columns)
          .single();
      _assertSessionUser(report.userId);
      return Report.fromRemote(row);
    } catch (_) {
      // La respuesta puede perderse después de confirmar el INSERT. Se verifica
      // el UUID estable antes de declarar éxito o eliminar una foto vinculada.
      Report? confirmed;
      var checked = false;
      try {
        confirmed = await findById(report.id);
        checked = true;
      } catch (_) {}
      if (confirmed != null &&
          confirmed.userId == _userId &&
          confirmed.isActive &&
          _matches(confirmed, payload)) {
        return confirmed;
      }
      if (checked) await _cleanup(desiredPath);
      rethrow;
    }
  });

  Future<Report> update(Report report, {required DateTime expectedUpdatedAt}) =>
      _guard(() async {
        _assertOwner(report);
        final before = await findById(report.id);
        if (before == null || before.userId != _userId || !before.isActive) {
          throw const PermissionException(
            'Esta publicación ya no está disponible para editar.',
          );
        }
        if (before.custody == ItemCustody.prefecture &&
            report.custody != ItemCustody.prefecture) {
          throw const AppException(
            'La entrega declarada a Prefectura no puede revertirse.',
          );
        }
        final photo = report.photoPath == null
            ? null
            : await PublicationPhoto.read(report.photoPath!);
        final desiredPath =
            photo?.objectPath(report.userId, report.id) ??
            report.photoObjectPath;
        final payload = {...report.toRemote(), 'photo_path': desiredPath};
        if (_matches(before, payload)) return before;
        if (!before.updatedAt.isAtSameMomentAs(expectedUpdatedAt)) {
          throw const AppException(
            'La publicación cambió. Abre de nuevo el detalle antes de editar.',
          );
        }
        await _upload(report, photo);
        Report? confirmed;
        try {
          _assertOwner(report);
          final row = await _client
              .from('found_items')
              .update(payload)
              .eq('id', report.id)
              .eq('finder_id', report.userId)
              .eq('status', 'active')
              .eq('updated_at', expectedUpdatedAt.toUtc().toIso8601String())
              .select(columns)
              .maybeSingle();
          if (row == null) {
            throw const AppException(
              'La publicación cambió. Vuelve a abrir su detalle.',
            );
          }
          _assertSessionUser(report.userId);
          confirmed = Report.fromRemote(row);
        } catch (_) {
          var checked = false;
          try {
            final row = await findById(report.id);
            _assertSessionUser(report.userId);
            checked = true;
            if (row != null &&
                row.userId == report.userId &&
                row.isActive &&
                _matches(row, payload)) {
              confirmed = row;
            }
          } catch (_) {}
          if (confirmed == null) {
            if (checked && desiredPath != before.photoObjectPath) {
              await _cleanup(desiredPath);
            }
            rethrow;
          }
        }
        if (before.photoObjectPath != desiredPath) {
          await _cleanup(before.photoObjectPath);
        }
        return confirmed;
      });

  Future<Report> withdraw(Report report) => _guard(() async {
    _assertOwner(report);
    try {
      final row = await _client
          .from('found_items')
          .update({'status': 'withdrawn'})
          .eq('id', report.id)
          .eq('finder_id', report.userId)
          .eq('status', 'active')
          .eq('updated_at', report.updatedAt.toUtc().toIso8601String())
          .select(columns)
          .maybeSingle();
      _assertSessionUser(report.userId);
      if (row == null) {
        throw const AppException(
          'La publicación cambió. Actualiza el detalle antes de retirarla.',
        );
      }
      // La BD ya desvinculó la foto: el archivo se puede borrar.
      await _cleanup(report.photoObjectPath);
      return Report.fromRemote(row);
    } catch (_) {
      // Un retiro confirmado también es seguro de reintentar si se perdió su
      // respuesta. Nunca se intenta reactivar ni sobrescribir una versión nueva.
      try {
        final confirmed = await findById(report.id);
        _assertSessionUser(report.userId);
        if (confirmed?.userId == report.userId &&
            confirmed?.status == ReportStatus.withdrawn) {
          await _cleanup(report.photoObjectPath);
          return confirmed!;
        }
      } catch (_) {}
      rethrow;
    }
  });

  Future<String> signedPhotoUrl(String path) => _guard(() async {
    final uid = _userId;
    final url = await _client.storage.from(bucket).createSignedUrl(path, 120);
    _assertSessionUser(uid);
    return url;
  });

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action().timeout(const Duration(seconds: 45));
    } on AppException {
      rethrow;
    } on sb.PostgrestException catch (error) {
      if (error.code == '42501') {
        throw const PermissionException(
          'No tienes permiso para modificar esta publicación.',
        );
      }
      if (error.code == 'PGRST205' || error.code == '42P01') {
        throw const StorageException(
          'El servicio de hallazgos todavía no está disponible. Intenta más tarde.',
        );
      }
      throw const StorageException(
        'No pudimos confirmar los cambios. Reintenta o actualiza el detalle.',
      );
    } on sb.StorageException {
      throw const StorageException(
        'No pudimos guardar o consultar la fotografía. Revisa tu conexión y reintenta.',
      );
    } on SocketException {
      throw const NetworkException(
        'Revisa tu conexión a internet e intenta de nuevo.',
      );
    } on TimeoutException {
      throw const NetworkException(
        'No pudimos confirmar la operación a tiempo. Reintenta con este mismo formulario.',
      );
    } catch (error) {
      throw AppException(
        'No pudimos consultar el servicio de hallazgos. Intenta de nuevo.',
        cause: error,
      );
    }
  }
}

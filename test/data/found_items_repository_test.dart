import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:escom_perdidos/core/constants/escom.dart';
import 'package:escom_perdidos/core/errors/app_exception.dart';
import 'package:escom_perdidos/data/models/publication_photo.dart';
import 'package:escom_perdidos/data/models/report.dart';
import 'package:escom_perdidos/data/models/report_filter.dart';
import 'package:escom_perdidos/data/models/user.dart';
import 'package:escom_perdidos/data/services/media_service.dart';
import 'package:escom_perdidos/viewmodels/reports_viewmodel.dart';
import 'package:escom_perdidos/viewmodels/report_form_viewmodel.dart';
import 'package:escom_perdidos/data/repositories/found_items_repository.dart';
import 'package:escom_perdidos/data/services/supabase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

const uid = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
const other = 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
const id = '11111111-1111-4111-8111-111111111111';
Report fixture({String owner = uid, String identifier = id}) => Report(
  id: identifier,
  userId: owner,
  type: ReportType.found,
  title: 'Termo azul',
  description: 'Termo azul de prueba',
  category: ItemCategory.bottles,
  location: 'Biblioteca',
  eventDate: DateTime(2026, 1, 1),
  status: ReportStatus.active,
  custody: ItemCustody.student,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// HTTP controlado; todas las peticiones pasan por el SDK real. RLS se prueba
/// por separado en PostgreSQL, no se presupone que este doble pruebe el servidor.
class Backend {
  final rows = <String, Map<String, dynamic>>{};
  final photos = <String>{};
  final requests = <http.Request>[];
  bool failWrite = false;
  bool loseInsertReply = false;
  bool loseUpdateReply = false;
  bool failUpload = false;
  int inserts = 0;
  String sessionOwner = uid;
  Future<void> Function()? onNextRead;
  Future<void> Function()? onNextUpload;
  Future<void> Function()? onNextSign;
  Future<void> Function()? onNextUpdate;
  late final sb.SupabaseClient client = sb.SupabaseClient(
    'https://test.supabase.co',
    'sb_publishable_test',
    authOptions: const sb.AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(handle),
  );
  Map<String, dynamic> remote(Report r) => {
    ...r.toRemote(),
    'id': r.id,
    'finder_id': r.userId,
    'status': switch (r.status) {
      ReportStatus.active => 'active',
      ReportStatus.withdrawn => 'withdrawn',
      _ => 'returned',
    },
    'created_at': r.createdAt.toUtc().toIso8601String(),
    'updated_at': r.updatedAt.toUtc().toIso8601String(),
  };
  http.Response json(Object? data, [int status = 200]) => http.Response(
    jsonEncode(data),
    status,
    request: requests.last,
    headers: {'content-type': 'application/json'},
  );

  /// Subconjunto de PostgREST que usa el catálogo: ilike repetido sobre
  /// search_text, eq, gte/lte, order compuesto y el cursor `or`.
  List<Map<String, dynamic>> catalogQuery(
    List<Map<String, dynamic>> rows,
    Uri url,
  ) {
    String searchText(Map<String, dynamic> r) => ReportFilter.normalize(
      '${r['title']} ${r['description']} ${r['zone']} '
      '${ItemCategory.values.byName(r['category'] as String).label}',
    );
    Comparable value(Map<String, dynamic> r, String column) =>
        column == 'title' ? r[column] as String : '${r[column]}';
    var result = rows;
    final all = url.queryParametersAll;
    for (final pattern in all['search_text'] ?? const <String>[]) {
      final word = pattern
          .substring('ilike.%'.length, pattern.length - 1)
          .replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
      result = result.where((r) => searchText(r).contains(word)).toList();
    }
    for (final column in ['category', 'zone']) {
      final filter = url.queryParameters[column];
      if (filter != null) {
        result = result.where((r) => 'eq.${r[column]}' == filter).toList();
      }
    }
    for (final filter in all['found_on'] ?? const <String>[]) {
      final day = filter.substring(4);
      result = result.where((r) {
        final current = r['found_on'] as String;
        return filter.startsWith('gte.')
            ? current.compareTo(day) >= 0
            : current.compareTo(day) <= 0;
      }).toList();
    }
    final order = url.queryParameters['order'];
    final keys = order == null
        ? <(String, bool)>[]
        : [
            for (final part in order.split(','))
              (part.split('.').first, part.split('.')[1] == 'asc'),
          ];
    int compare(Map<String, dynamic> a, Map<String, dynamic> b) {
      for (final (column, ascending) in keys) {
        final c = value(a, column).compareTo(value(b, column));
        if (c != 0) return ascending ? c : -c;
      }
      return 0;
    }

    result.sort(compare);
    final cursor = url.queryParameters['or'];
    if (cursor != null) {
      final match = RegExp(
        r'^\((\w+)\.(lt|gt)\."((?:[^"\\]|\\.)*)",and\(\w+\.eq\."(?:[^"\\]|\\.)*",id\.gt\.([\w-]+)\)\)$',
      ).firstMatch(cursor)!;
      final column = match[1]!;
      final lastValue = match[3]!.replaceAllMapped(
        RegExp(r'\\(.)'),
        (m) => m[1]!,
      );
      final lastId = match[4]!;
      // created_at llega como ISO UTC; se compara como instante.
      int against(Map<String, dynamic> r) => column == 'created_at'
          ? DateTime.parse(
              r[column] as String,
            ).compareTo(DateTime.parse(lastValue))
          : value(r, column).compareTo(lastValue);
      result = result.where((r) {
        final c = against(r);
        final after = match[2] == 'gt' ? c > 0 : c < 0;
        return after || (c == 0 && (r['id'] as String).compareTo(lastId) > 0);
      }).toList();
    }
    return result;
  }

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path == '/auth/v1/token') {
      final claims = base64Url
          .encode(
            utf8.encode(
              jsonEncode({
                'sub': sessionOwner,
                'exp':
                    DateTime.now()
                        .add(const Duration(hours: 1))
                        .millisecondsSinceEpoch ~/
                    1000,
              }),
            ),
          )
          .replaceAll('=', '');
      return json({
        'access_token': 'eyJhbGciOiJIUzI1NiJ9.$claims.signature',
        'refresh_token': 'test-refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': sessionOwner,
          'aud': 'authenticated',
          'role': 'authenticated',
          'email': 'test@example.org',
          'created_at': '2026-01-01T00:00:00Z',
        },
      });
    }
    if (path.startsWith('/storage/v1/object/sign/')) {
      final action = onNextSign;
      onNextSign = null;
      await action?.call();
      return json({
        'signedURL': '/object/sign/found-item-photos/test.png?token=test',
      });
    }
    if (path == '/storage/v1/object/list/found-item-photos') {
      final prefix = (jsonDecode(request.body) as Map)['prefix'] as String;
      return json([
        for (final p in photos)
          if (p.startsWith('$prefix/'))
            {'id': p, 'name': p.substring(prefix.length + 1)},
      ]);
    }
    if (path.startsWith('/storage/v1/object/') && request.method == 'POST') {
      if (failUpload) {
        return json({
          'statusCode': '403',
          'error': 'Unauthorized',
          'message': 'Upload rejected',
        }, 403);
      }
      photos.add(
        path.substring('/storage/v1/object/found-item-photos/'.length),
      );
      final action = onNextUpload;
      onNextUpload = null;
      await action?.call();
      return json({'Key': path.substring('/storage/v1/object/'.length)});
    }
    if (path == '/storage/v1/object/found-item-photos' &&
        request.method == 'DELETE') {
      for (final item in (jsonDecode(request.body)['prefixes'] as List)) {
        photos.remove(item);
      }
      return json([]);
    }
    if (path == '/rest/v1/found_items') {
      if (request.method == 'GET' && onNextRead != null) {
        final action = onNextRead!;
        onNextRead = null;
        await action();
      }
      final query = request.url.queryParameters;
      if (request.method == 'POST') {
        inserts++;
        if (failWrite) return json({'code': '42501', 'message': 'denied'}, 403);
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        final row = {
          ...data,
          'finder_id': sessionOwner,
          'status': 'active',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        };
        rows[data['id'] as String] = row;
        if (loseInsertReply) {
          throw const SocketException('Controlled response loss');
        }
        return json(row, 201);
      }
      var found = rows.values
          .where(
            (r) => r['status'] == 'active' || r['finder_id'] == sessionOwner,
          )
          .toList();
      for (final key in ['id', 'finder_id', 'status', 'updated_at']) {
        final filter = query[key];
        if (filter != null && filter.startsWith('eq.')) {
          found = found
              .where(
                (r) => key == 'updated_at'
                    ? DateTime.parse(
                        r[key] as String,
                      ).isAtSameMomentAs(DateTime.parse(filter.substring(3)))
                    : r[key] == filter.substring(3),
              )
              .toList();
        }
      }
      if (request.method == 'GET') found = catalogQuery(found, request.url);
      if (request.method == 'PATCH') {
        if (failWrite) return json({'code': '42501', 'message': 'denied'}, 403);
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        found = found
            .where(
              (r) => r['finder_id'] == sessionOwner && r['status'] == 'active',
            )
            .toList();
        for (final row in found) {
          row.addAll(data);
          // Igual que el trigger: una publicación inactiva no enlaza su foto.
          if (row['status'] != 'active') row['photo_path'] = null;
          row['updated_at'] = '2026-01-02T00:00:00Z';
        }
        final action = onNextUpdate;
        onNextUpdate = null;
        await action?.call();
        if (loseUpdateReply) {
          throw const SocketException('Controlled response loss');
        }
      }
      if (request.headers['accept']?.contains('vnd.pgrst.object') ?? false) {
        return found.isEmpty
            ? json({'code': 'PGRST116', 'message': 'none'}, 406)
            : json(found.single);
      }
      final offset = int.tryParse(query['offset'] ?? '') ?? 0;
      final limit = int.tryParse(query['limit'] ?? '') ?? found.length;
      return json(found.skip(offset).take(limit).toList());
    }
    throw StateError('Unexpected request ${request.method} $path');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Backend backend;
  late FoundItemsRepository repository;
  setUp(() async {
    backend = Backend();
    await backend.client.auth.signInWithPassword(
      email: 'test@example.org',
      password: 'test-password',
    );
    repository = FoundItemsRepository(SupabaseService(client: backend.client));
  });
  tearDown(() => backend.client.dispose());

  Future<void> switchAccount() async {
    backend.sessionOwner = other;
    await backend.client.auth.signInWithPassword(
      email: 'other@example.org',
      password: 'test-password',
    );
  }

  Future<String> photoFile() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff0055a5), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(2, 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final dir = await Directory.systemTemp.createTemp('found-photo-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/safe.png';
    await File(path).writeAsBytes(data!.buffer.asUint8List());
    return path;
  }

  test(
    'catálogo consulta active, Mis hallazgos filtra autor y no pide perfiles privados',
    () async {
      backend.rows[id] = backend.remote(fixture());
      backend.rows['22222222-2222-4222-8222-222222222222'] = backend.remote(
        fixture(
          owner: other,
          identifier: '22222222-2222-4222-8222-222222222222',
        ),
      );
      expect(await repository.fetchCatalog(const ReportFilter()), hasLength(2));
      expect(await repository.fetchMine(), hasLength(1));
      final reads = backend.requests
          .where((r) => r.url.path.startsWith('/rest/'))
          .toList();
      expect(reads.first.url.queryParameters['status'], 'eq.active');
      expect(reads.last.url.queryParameters['finder_id'], 'eq.$uid');
      expect(
        reads.every(
          (r) =>
              r.url.queryParameters['select'] == FoundItemsRepository.columns,
        ),
        isTrue,
      );
      expect(
        backend.requests.any((r) => r.url.path.contains('profiles')),
        isFalse,
      );
    },
  );

  test(
    'create liga autor a la sesión y no envía fechas ni estado arbitrarios',
    () async {
      final saved = await repository.create(fixture());
      expect(saved.id, id);
      final body =
          jsonDecode(
                backend.requests
                    .singleWhere(
                      (r) =>
                          r.url.path == '/rest/v1/found_items' &&
                          r.method == 'POST',
                    )
                    .body,
              )
              as Map;
      expect(
        body.keys,
        containsAll(['id', 'title', 'category', 'zone', 'custody']),
      );
      expect(body['finder_id'], uid);
      for (final key in [
        'status',
        'created_at',
        'updated_at',
        'contact',
        'boleta',
        'email',
        'phone',
      ]) {
        expect(body.containsKey(key), isFalse);
      }
      await repository.create(fixture());
      expect(
        backend.inserts,
        1,
        reason: 'El UUID estable hace seguro reintentar la misma publicación',
      );
    },
  );

  test(
    'cambiar de cuenta durante la preparación no publica el formulario de otra sesión',
    () async {
      backend.onNextRead = () async {
        backend.sessionOwner = other;
        await backend.client.auth.signInWithPassword(
          email: 'other@example.org',
          password: 'test-password',
        );
      };
      await expectLater(
        repository.create(fixture()),
        throwsA(isA<AuthException>()),
      );
      expect(backend.inserts, 0);
    },
  );

  Report numbered(int index, {DateTime? createdAt}) => fixture(
    identifier: '11111111-1111-4111-8111-${index.toString().padLeft(12, '0')}',
  ).copyWithCreated(createdAt ?? DateTime.utc(2026, 1, 1, 0, index));

  test(
    'catálogo pide páginas de 20 por cursor y las nuevas no desplazan páginas',
    () async {
      for (var index = 0; index < 45; index++) {
        final r = numbered(index);
        backend.rows[r.id] = backend.remote(r);
      }
      const filter = ReportFilter();
      final first = await repository.fetchCatalog(filter);
      expect(first, hasLength(20));
      expect(first.first.id, numbered(44).id, reason: 'más reciente primero');
      // Una publicación nueva entre páginas no repite ni salta filas.
      final fresh = numbered(99, createdAt: DateTime.utc(2027));
      backend.rows[fresh.id] = backend.remote(fresh);
      final second = await repository.fetchCatalog(filter, after: first.last);
      final third = await repository.fetchCatalog(filter, after: second.last);
      final ids = [...first, ...second, ...third].map((r) => r.id).toList();
      expect(second, hasLength(20));
      expect(third, hasLength(5));
      expect(ids.toSet(), hasLength(45));
      expect(ids, isNot(contains(fresh.id)));
      final reads = backend.requests
          .where((r) => r.url.path == '/rest/v1/found_items')
          .toList();
      expect(
        reads.every((r) => r.url.queryParameters['limit'] == '20'),
        isTrue,
      );
      expect(reads.first.url.queryParameters['or'], isNull);
      expect(reads[1].url.queryParameters['or'], startsWith('(created_at.lt.'));
      expect(
        reads.first.url.queryParameters['order'],
        'created_at.desc.nullslast,id.asc.nullslast',
      );
    },
  );

  test(
    'Explorar pagina con scroll e Inicio reutiliza la primera página',
    () async {
      for (var index = 0; index < 25; index++) {
        final r = numbered(index);
        backend.rows[r.id] = backend.remote(r);
      }
      final vm = ReportsViewModel(repository: repository);
      addTearDown(vm.dispose);
      vm.bindUser(uid);
      await Future<void>.delayed(Duration.zero);
      await vm.load();
      bool catalogRead(http.Request r) =>
          r.url.path == '/rest/v1/found_items' &&
          r.url.queryParameters['status'] == 'eq.active';
      final firstReads = backend.requests.where(catalogRead).length;
      expect(vm.catalog, hasLength(20));
      expect(vm.recentFound, hasLength(20));
      expect(vm.catalogHasMore, isTrue);
      await vm.loadMoreCatalog();
      expect(vm.catalog, hasLength(25));
      expect(vm.catalog.map((r) => r.id).toSet(), hasLength(25));
      expect(vm.catalogHasMore, isFalse);
      expect(vm.recentFound, hasLength(20), reason: 'Inicio no crece');
      await vm.loadMoreCatalog();
      expect(
        backend.requests.where(catalogRead).length,
        firstReads + 1,
        reason: 'sin más páginas no consulta',
      );
      await vm.search(const ReportFilter(query: 'termo'));
      expect(vm.catalogFilter.query, 'termo');
      expect(vm.catalog, hasLength(20));
      await vm.search(const ReportFilter(query: 'audifonos'));
      expect(vm.catalog, isEmpty);
      expect(vm.recentFound, hasLength(20));
    },
  );

  test('una búsqueda anterior que responde tarde no pisa la actual', () async {
    final source = SlowRepository();
    final vm = ReportsViewModel(repository: source);
    addTearDown(vm.dispose);
    vm.bindUser(uid);
    await Future<void>.delayed(Duration.zero);
    await vm.search(const ReportFilter(query: 'llaves'));
    source.pendingLoad.complete([fixture()]);
    await Future<void>.delayed(Duration.zero);
    expect(vm.catalogFilter.query, 'llaves');
    expect(vm.catalog, isEmpty);
    expect(vm.catalogLoading, isFalse);
  });

  test('búsqueda, filtros y orden se resuelven en el servidor', () async {
    final keys = fixture(identifier: '33333333-3333-4333-8333-333333333333')
        .copyWith(
          title: 'Llaves, (casa) "Tec"',
          description: 'Llavero con un dije de cafetería',
          category: ItemCategory.keys,
          location: 'Cafetería',
          eventDate: DateTime(2026, 2, 10),
        );
    backend.rows[keys.id] = backend.remote(keys);
    backend.rows[id] = backend.remote(fixture());
    final filter = ReportFilter(
      query: '  CAFETERÍA 100%_ ',
      category: ItemCategory.keys,
      location: 'Cafetería',
      foundFrom: DateTime(2026, 2, 1),
      foundTo: DateTime(2026, 2, 28),
      sort: ReportSort.title,
    );
    expect(filter.words, ['cafeteria', '100%_']);
    expect(await repository.fetchCatalog(filter), isEmpty);
    final read = backend.requests.last.url;
    expect(read.queryParametersAll['search_text'], [
      'ilike.%cafeteria%',
      r'ilike.%100\%\_%',
    ]);
    expect(read.queryParameters['category'], 'eq.keys');
    expect(read.queryParameters['zone'], 'eq.Cafetería');
    expect(read.queryParametersAll['found_on'], [
      'gte.2026-02-01',
      'lte.2026-02-28',
    ]);
    expect(
      read.queryParameters['order'],
      'title.asc.nullslast,id.asc.nullslast',
    );

    final match = await repository.fetchCatalog(
      filter.copyWith(query: 'cafeteria llaves'),
    );
    expect(
      match.single.id,
      keys.id,
      reason: 'incluye la etiqueta de categoría',
    );
    // El cursor de un título con comas, paréntesis y comillas va entrecomillado.
    expect(
      await repository.fetchCatalog(filter.copyWith(query: ''), after: keys),
      isEmpty,
    );
    expect(
      backend.requests.last.url.queryParameters['or'],
      r'(title.gt."Llaves, (casa) \"Tec\"",and(title.eq."Llaves, (casa) \"Tec\"",id.gt.33333333-3333-4333-8333-333333333333))',
    );
  });

  test(
    'detalle y URL firmada rechazan respuestas de la cuenta anterior',
    () async {
      backend.rows[id] = backend.remote(fixture());
      backend.onNextRead = switchAccount;
      await expectLater(repository.findById(id), throwsA(isA<AuthException>()));
      backend.sessionOwner = uid;
      await backend.client.auth.signInWithPassword(
        email: 'test@example.org',
        password: 'test-password',
      );
      backend.onNextSign = switchAccount;
      await expectLater(
        repository.signedPhotoUrl('$uid/$id/photo.png'),
        throwsA(isA<AuthException>()),
      );
    },
  );

  test(
    'cambio de cuenta durante upload impide crear o editar después',
    () async {
      final path = await photoFile();
      backend.onNextUpload = switchAccount;
      await expectLater(
        repository.create(fixture().copyWith(photoPath: path)),
        throwsA(isA<AppException>()),
      );
      expect(backend.inserts, 0);
      backend.sessionOwner = uid;
      await backend.client.auth.signInWithPassword(
        email: 'test@example.org',
        password: 'test-password',
      );
      backend.rows[id] = backend.remote(fixture());
      backend.onNextUpload = switchAccount;
      await expectLater(
        repository.update(
          fixture().copyWith(photoPath: path),
          expectedUpdatedAt: fixture().updatedAt,
        ),
        throwsA(isA<AppException>()),
      );
      expect(backend.requests.where((r) => r.method == 'PATCH'), isEmpty);
      expect(backend.requests.where((r) => r.method == 'DELETE'), isEmpty);
    },
  );

  test(
    'retiro con respuesta perdida se confirma y permite reintento',
    () async {
      backend.rows[id] = backend.remote(fixture());
      backend.loseUpdateReply = true;
      expect(
        (await repository.withdraw(fixture())).status,
        ReportStatus.withdrawn,
      );
      backend.loseUpdateReply = false;
      expect(
        (await repository.withdraw(fixture())).status,
        ReportStatus.withdrawn,
      );
      expect(backend.rows, hasLength(1));
      expect(await repository.fetchCatalog(const ReportFilter()), isEmpty);
      expect(await repository.fetchMine(), hasLength(1));
    },
  );

  test(
    'respuesta de edición confirmada con cambio de cuenta no se entrega a B',
    () async {
      backend.rows[id] = backend.remote(fixture());
      backend.onNextUpdate = switchAccount;
      await expectLater(
        repository.update(
          fixture().copyWith(title: 'Termo editado'),
          expectedUpdatedAt: fixture().updatedAt,
        ),
        throwsA(isA<AuthException>()),
      );
      expect(
        backend.rows[id]!['title'],
        'Termo editado',
        reason:
            'El servidor puede confirmar antes del cambio; la sesión B no recibe esa confirmación',
      );
    },
  );

  test('rechazo del servidor no se convierte en publicación exitosa', () async {
    backend.failWrite = true;
    await expectLater(
      repository.create(fixture()),
      throwsA(isA<PermissionException>()),
    );
    expect(backend.rows, isEmpty);
  });

  test(
    'respuesta perdida se confirma leyendo el mismo UUID sin duplicar',
    () async {
      backend.loseInsertReply = true;
      expect((await repository.create(fixture())).id, id);
      expect(backend.inserts, 1);
      expect(backend.rows, hasLength(1));
    },
  );

  test(
    'rechaza objetos perdidos, autor ajeno y devolución confirmada antes de escribir',
    () async {
      for (final report in [
        fixture().copyWith(type: ReportType.lost),
        fixture(owner: other),
        fixture().copyWith(status: ReportStatus.returned),
      ]) {
        await expectLater(
          repository.create(report),
          throwsA(isA<AppException>()),
        );
      }
      expect(backend.inserts, 0);
    },
  );

  test(
    'update usa versión, permite Prefectura sin confirmar devolución y rechaza reversión',
    () async {
      final original = await repository.create(fixture());
      final saved = await repository.update(
        original.copyWith(custody: ItemCustody.prefecture),
        expectedUpdatedAt: original.updatedAt,
      );
      expect(saved.status, ReportStatus.active);
      expect(saved.custody, ItemCustody.prefecture);
      final patch = backend.requests.lastWhere((r) => r.method == 'PATCH');
      expect(patch.url.queryParameters['updated_at'], isNotNull);
      expect((jsonDecode(patch.body) as Map).containsKey('status'), isFalse);
      await expectLater(
        repository.update(
          saved.copyWith(custody: ItemCustody.student),
          expectedUpdatedAt: saved.updatedAt,
        ),
        throwsA(isA<AppException>()),
      );
    },
  );

  test('rechaza edición obsoleta y retirar nunca envía DELETE', () async {
    final original = await repository.create(fixture());
    backend.rows[id]!['updated_at'] = '2026-01-03T00:00:00Z';
    await expectLater(
      repository.update(
        original.copyWith(title: 'Termo cambiado'),
        expectedUpdatedAt: original.updatedAt,
      ),
      throwsA(isA<AppException>()),
    );
    final latest = await repository.findById(id);
    expect((await repository.withdraw(latest!)).status, ReportStatus.withdrawn);
    expect(await repository.fetchCatalog(const ReportFilter()), isEmpty);
    expect(await repository.fetchMine(), hasLength(1));
    expect(backend.requests.any((r) => r.method == 'DELETE'), isFalse);
  });

  test(
    'fotografía real validada usa bucket privado, ruta propia y URL temporal',
    () async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(
        recorder,
      ).drawColor(const ui.Color(0xff0055a5), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(2, 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      final dir = await Directory.systemTemp.createTemp('found-photo-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/safe.png';
      await File(path).writeAsBytes(data!.buffer.asUint8List());
      final saved = await repository.create(
        fixture().copyWith(photoPath: path),
      );
      expect(saved.photoObjectPath, startsWith('$uid/$id/'));
      expect(saved.photoPath, isNull);
      final url = await repository.signedPhotoUrl(saved.photoObjectPath!);
      expect(url, contains('/object/sign/'));
      final sign = backend.requests.lastWhere(
        (r) => r.url.path.contains('/object/sign/'),
      );
      expect(jsonDecode(sign.body)['expiresIn'], 120);
      final upload = backend.requests.singleWhere(
        (r) =>
            r.url.path.startsWith('/storage/v1/object/found-item-photos/') &&
            r.method == 'POST',
      );
      expect(upload.headers['content-type'], startsWith('multipart/form-data'));
      expect(
        utf8.decode(upload.bodyBytes, allowMalformed: true).toLowerCase(),
        contains('content-type: image/png'),
      );
      expect(upload.headers['x-upsert'], 'false');
      final cleared = await repository.update(
        saved.copyWith(clearRemotePhoto: true),
        expectedUpdatedAt: saved.updatedAt,
      );
      expect(cleared.photoObjectPath, isNull);
      expect(backend.photos, isEmpty);
      backend.failUpload = true;
      await expectLater(
        repository.create(
          fixture(
            identifier: '22222222-2222-4222-8222-222222222222',
          ).copyWith(photoPath: path),
        ),
        throwsA(isA<StorageException>()),
      );
      expect(backend.rows, hasLength(1));
      backend.failUpload = false;
      backend.failWrite = true;
      await expectLater(
        repository.create(
          fixture(
            identifier: '33333333-3333-4333-8333-333333333333',
          ).copyWith(photoPath: path),
        ),
        throwsA(isA<PermissionException>()),
      );
      expect(
        backend.photos,
        isEmpty,
        reason:
            'El archivo provisional se limpia si el servidor rechazó el INSERT',
      );
    },
  );

  test(
    'retirar borra la foto y el barrido limpia devoluciones recientes',
    () async {
      const photo = '$uid/$id/55555555-5555-4555-8555-555555555555.jpg';
      const returnedId = '22222222-2222-4222-8222-222222222222';
      const returnedPhoto =
          '$uid/$returnedId/66666666-6666-4666-8666-666666666666.png';
      const activeId = '33333333-3333-4333-8333-333333333333';
      const activePhoto =
          '$uid/$activeId/77777777-7777-4777-8777-777777777777.png';
      backend.photos.addAll([photo, returnedPhoto, activePhoto]);
      backend.rows[id] = {...backend.remote(fixture()), 'photo_path': photo};
      final current = await repository.findById(id);
      final withdrawn = await repository.withdraw(current!);
      expect(withdrawn.photoObjectPath, isNull);
      expect(backend.photos, isNot(contains(photo)));

      final now = DateTime.now().toUtc();
      final returned = Report.fromRemote({
        ...backend.remote(fixture(identifier: returnedId)),
        'status': 'returned',
        'updated_at': now.toIso8601String(),
      });
      final active = Report.fromRemote({
        ...backend.remote(fixture(identifier: activeId)),
        'photo_path': activePhoto,
        'updated_at': now.toIso8601String(),
      });
      await repository.purgeInactivePhotos([returned, active]);
      expect(backend.photos, {activePhoto});
      final lists = backend.requests.where(
        (r) => r.url.path.contains('/list/'),
      );
      expect(lists, hasLength(1));
      await repository.purgeInactivePhotos([returned, active]);
      expect(
        backend.requests.where((r) => r.url.path.contains('/list/')),
        hasLength(1),
        reason: 'Cada publicación se barre una sola vez por sesión',
      );
    },
  );

  test('prefecture_at se lee y calcula el fin de la visibilidad', () {
    final report = Report.fromRemote({
      ...backend.remote(fixture()),
      'custody': 'prefecture',
      'prefecture_at': '2026-12-01T10:00:00Z',
    });
    expect(report.inPrefecture, isTrue);
    expect(report.visibleUntil, DateTime.utc(2027, 1, 30, 10));
    expect(Report.fromRemote(backend.remote(fixture())).visibleUntil, isNull);
  });

  test('validación rechaza SVG, GIF, archivos vacíos y exceso de tamaño', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('<svg/>')),
      Uint8List.fromList(utf8.encode('GIF89a')),
      Uint8List(PublicationPhoto.maxBytes + 1),
    ]) {
      expect(
        () => PublicationPhoto.inspect(bytes),
        throwsA(isA<AppException>()),
      );
    }
  });
  test('firmas JPEG, PNG y WebP y límite exacto de 3 MiB', () {
    final samples = <List<int>, String>{
      [0xff, 0xd8, 0xff]: 'image/jpeg',
      [137, 80, 78, 71, 13, 10, 26, 10]: 'image/png',
      [82, 73, 70, 70, 0, 0, 0, 0, 87, 69, 66, 80]: 'image/webp',
    };
    for (final entry in samples.entries) {
      final bytes = Uint8List(PublicationPhoto.maxBytes)..setAll(0, entry.key);
      expect(PublicationPhoto.inspect(bytes).mimeType, entry.value);
    }
  });

  test('una firma PNG con contenido corrupto no se acepta como foto', () async {
    final dir = await Directory.systemTemp.createTemp('invalid-found-photo-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/corrupt.png');
    await file.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10, 0]);
    await expectLater(
      PublicationPhoto.read(file.path),
      throwsA(isA<AppException>()),
    );
  });
  test(
    'una respuesta tardía de la cuenta anterior no rellena el catálogo de otra sesión',
    () async {
      final source = SlowRepository();
      final vm = ReportsViewModel(repository: source);
      addTearDown(vm.dispose);
      vm.bindUser(uid);
      await Future<void>.delayed(Duration.zero);
      vm.bindUser(other);
      await Future<void>.delayed(Duration.zero);
      source.pendingLoad.complete([fixture()]);
      await Future<void>.delayed(Duration.zero);
      expect(vm.recentFound, isEmpty);
      expect(vm.byId(id), isNull);
      expect(vm.mine(uid), isEmpty);
    },
  );

  test(
    'formulario bloquea doble envío y conserva UUID durante la confirmación',
    () async {
      final source = SlowRepository();
      source.pendingLoad.complete([]);
      final vm = ReportsViewModel(repository: source);
      vm.bindUser(uid);
      await Future<void>.delayed(Duration.zero);
      final form = ReportFormViewModel(
        reports: vm,
        media: MediaService(),
        author: AppUser(
          id: uid,
          name: 'Ana',
          email: 'test@example.org',
          provider: 'supabase',
          createdAt: DateTime(2026),
        ),
      );
      addTearDown(form.dispose);
      addTearDown(vm.dispose);
      final first = form.save(
        title: 'Termo azul',
        description: 'Termo azul de prueba',
      );
      expect(
        await form.save(
          title: 'Termo azul',
          description: 'Termo azul de prueba',
        ),
        contains('Espera'),
      );
      expect(source.creates, 1);
      source.pendingSave.complete(source.sent!);
      expect(await first, isNull);
      expect(form.savedReport!.id, source.sent!.id);
      expect(vm.recentFound.single.id, source.sent!.id);
    },
  );

  test('URL tardía de A no se entrega ni se almacena en la sesión B', () async {
    final source = SlowRepository();
    source.pendingLoad.complete([]);
    final vm = ReportsViewModel(repository: source);
    addTearDown(vm.dispose);
    vm.bindUser(uid);
    await Future<void>.delayed(Duration.zero);
    final pending = vm.photoUrl('private-photo');
    final rejected = expectLater(pending, throwsA(isA<AuthException>()));
    vm.bindUser(other);
    await Future<void>.delayed(Duration.zero);
    source.pendingPhoto.complete('https://test.invalid/account-a');
    await rejected;
    expect(
      await vm.photoUrl('private-photo'),
      'https://test.invalid/account-b',
    );
    expect(source.photoReads, 2);
    expect(
      await vm.photoUrl('private-photo'),
      'https://test.invalid/account-b',
    );
    expect(source.photoReads, 2);
    vm.bindUser(null);
    expect(vm.byId(id), isNull);
    expect(vm.mine(uid), isEmpty);
  });
}

class SlowRepository implements FoundItemsRepository {
  final pendingLoad = Completer<List<Report>>();
  final pendingSave = Completer<Report>();
  final pendingPhoto = Completer<String>();
  int photoReads = 0;
  int reads = 0;
  int creates = 0;
  Report? sent;
  @override
  Future<List<Report>> fetchCatalog(
    ReportFilter filter, {
    Report? after,
    int limit = FoundItemsRepository.pageSize,
  }) => reads++ == 0 ? pendingLoad.future : Future.value([]);
  @override
  Future<void> purgeInactivePhotos(Iterable<Report> mine) async {}
  @override
  Future<List<Report>> fetchMine() async => [];
  @override
  Future<String> signedPhotoUrl(String path) => photoReads++ == 0
      ? pendingPhoto.future
      : Future.value('https://test.invalid/account-b');
  @override
  Future<Report> create(Report report) {
    creates++;
    sent = report;
    return pendingSave.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

extension on Report {
  // `this.` explícito: la constante global `id` del test ocultaría el campo.
  Report copyWithCreated(DateTime createdAt) => Report(
    id: this.id,
    userId: userId,
    type: type,
    title: title,
    description: description,
    category: category,
    location: location,
    eventDate: eventDate,
    status: status,
    custody: custody,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

import 'dart:async';
import 'package:flutter/foundation.dart';

import '../core/errors/app_exception.dart';
import '../data/models/report.dart';
import '../data/models/report_filter.dart';
import '../data/models/user.dart';
import '../data/repositories/found_items_repository.dart';

/// Catálogo remoto paginado y publicaciones propias, aislados por sesión.
class ReportsViewModel extends ChangeNotifier {
  ReportsViewModel({required FoundItemsRepository repository})
    : _repository = repository;
  final FoundItemsRepository _repository;
  List<Report> _recent = const [];
  List<Report> _mine = const [];
  ReportFilter _catalogFilter = const ReportFilter();
  List<Report> _catalog = const [];
  int _catalogRequest = 0;
  bool _catalogLoading = false;
  bool _catalogLoadingMore = false;
  bool _catalogHasMore = false;
  String? _catalogError;
  final _details = <String, Report>{};
  final _photoUrls = <String, ({String url, DateTime expires})>{};
  String? _userId;
  int _session = 0;
  int _request = 0;
  bool _disposed = false;
  bool _loading = false;
  String? _error;
  bool get loading => _loading;
  int get sessionRevision => _session;
  String? get error => _error;

  /// Primera página del catálogo por fecha, para Inicio.
  List<Report> get recentFound => List.unmodifiable(_recent);

  /// Resultados de la búsqueda de Explorar, página a página.
  List<Report> get catalog => List.unmodifiable(_catalog);
  ReportFilter get catalogFilter => _catalogFilter;
  bool get catalogLoading => _catalogLoading;
  bool get catalogLoadingMore => _catalogLoadingMore;
  bool get catalogHasMore => _catalogHasMore;
  String? get catalogError => _catalogError;
  List<Report> mine(String uid) =>
      uid == _userId ? List.unmodifiable(_mine) : const [];
  Report? byId(String id) => _details[id];

  void bindUser(String? uid) {
    if (_userId == uid) return;
    _userId = uid;
    _session++;
    _request++;
    _recent = const [];
    _mine = const [];
    _catalogRequest++;
    _catalogFilter = const ReportFilter();
    _catalog = const [];
    _catalogLoading = _catalogLoadingMore = _catalogHasMore = false;
    _catalogError = null;
    _details.clear();
    _photoUrls.clear();
    _loading = uid != null;
    _error = null;
    final session = _session;
    scheduleMicrotask(() {
      if (_disposed || session != _session) return;
      notifyListeners();
      if (uid != null) unawaited(load());
    });
  }

  Future<void> load() async {
    if (_userId == null) return;
    final session = _session;
    final request = ++_request;
    _loading = true;
    _error = null;
    _notify();
    // Explorar se recarga con su búsqueda actual; con el filtro por defecto,
    // esa misma página sirve también para Inicio.
    final catalog = search(_catalogFilter, force: true);
    try {
      final lists = await Future.wait([
        if (_catalogFilter.isDefault)
          catalog.then((_) {
            final error = _catalogError;
            if (error != null) throw AppException(error);
            return _catalog;
          })
        else
          _repository.fetchCatalog(const ReportFilter()),
        _repository.fetchMine(),
      ]);
      if (_disposed || session != _session || request != _request) return;
      if (lists[1].any((r) => r.userId != _userId)) {
        throw const PermissionException(
          'No pudimos verificar tus publicaciones.',
        );
      }
      _recent = lists[0].where((r) => r.isActive).toList();
      _mine = lists[1];
      unawaited(_repository.purgeInactivePhotos(_mine));
      _details
        ..clear()
        ..addEntries(
          [..._recent, ..._mine, ..._catalog].map((r) => MapEntry(r.id, r)),
        );
    } catch (e) {
      if (!_disposed && session == _session && request == _request) {
        _error = userMessageFor(e);
      }
    } finally {
      if (!_disposed && session == _session && request == _request) {
        _loading = false;
        _notify();
      }
    }
  }

  /// Primera página de [filter]. Repetir el filtro vigente no consulta de nuevo,
  /// salvo con [force].
  Future<void> search(ReportFilter filter, {bool force = false}) async {
    if (_userId == null) return;
    if (!force && filter == _catalogFilter && _catalogRequest > 0) return;
    final session = _session;
    final request = ++_catalogRequest;
    _catalogFilter = filter;
    _catalog = const [];
    _catalogHasMore = false;
    _catalogLoading = true;
    _catalogLoadingMore = false;
    _catalogError = null;
    _notify();
    try {
      final page = await _repository.fetchCatalog(filter);
      if (!_validCatalog(session, request)) return;
      _catalog = page;
      _catalogHasMore = page.length == FoundItemsRepository.pageSize;
      for (final r in page) {
        _details[r.id] = r;
      }
    } catch (e) {
      if (_validCatalog(session, request)) _catalogError = userMessageFor(e);
    } finally {
      if (_validCatalog(session, request)) {
        _catalogLoading = false;
        _notify();
      }
    }
  }

  /// Siguiente página de la búsqueda vigente (scroll infinito).
  Future<void> loadMoreCatalog() async {
    if (_catalogLoading ||
        _catalogLoadingMore ||
        !_catalogHasMore ||
        _catalog.isEmpty) {
      return;
    }
    final session = _session;
    final request = _catalogRequest;
    _catalogLoadingMore = true;
    _catalogError = null;
    _notify();
    try {
      final page = await _repository.fetchCatalog(
        _catalogFilter,
        after: _catalog.last,
      );
      if (!_validCatalog(session, request)) return;
      final known = {for (final r in _catalog) r.id};
      _catalog = [..._catalog, ...page.where((r) => !known.contains(r.id))];
      _catalogHasMore = page.length == FoundItemsRepository.pageSize;
      for (final r in page) {
        _details[r.id] = r;
      }
    } catch (e) {
      if (_validCatalog(session, request)) _catalogError = userMessageFor(e);
    } finally {
      if (_validCatalog(session, request)) {
        _catalogLoadingMore = false;
        _notify();
      }
    }
  }

  bool _validCatalog(int session, int request) =>
      !_disposed && session == _session && request == _catalogRequest;

  Future<Report?> loadDetail(String id) async {
    final session = _session;
    final report = await _repository.findById(id);
    _assertSession(session);
    if (report == null) {
      _details.remove(id);
      _recent = _recent.where((r) => r.id != id).toList();
      _catalog = _catalog.where((r) => r.id != id).toList();
    } else {
      _store(report);
    }
    _notify();
    return report;
  }

  Future<Report> create(Report report, AppUser author) async {
    final session = _session;
    if (author.id != _userId || report.userId != _userId) {
      throw const PermissionException(
        'La sesión cambió. Inicia sesión de nuevo.',
      );
    }
    final saved = await _repository.create(report);
    _assertSession(session);
    _store(saved);
    return saved;
  }

  Future<Report> update(
    Report report, {
    required DateTime expectedUpdatedAt,
  }) async {
    final session = _session;
    final saved = await _repository.update(
      report,
      expectedUpdatedAt: expectedUpdatedAt,
    );
    _assertSession(session);
    _store(saved);
    return saved;
  }

  Future<void> withdraw(Report report) async {
    final session = _session;
    final saved = await _repository.withdraw(report);
    _assertSession(session);
    _store(saved);
  }

  void _store(Report report) {
    _request++;
    _loading = false;
    _error = null;
    _details[report.id] = report;
    _mine = [
      if (report.userId == _userId) report,
      ..._mine.where((r) => r.id != report.id),
    ];
    _recent = [
      if (report.isActive) report,
      ..._recent.where((r) => r.id != report.id),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final listed = _catalog.any((r) => r.id == report.id);
    if (listed) {
      // Una edición puede dejar de coincidir con la búsqueda; se corrige al
      // recargar. Lo retirado sale de inmediato.
      _catalog = [
        for (final r in _catalog)
          if (r.id != report.id) r else if (report.isActive) report,
      ];
    } else if (report.isActive && _catalogFilter.isDefault) {
      _catalog = [report, ..._catalog];
    }
    _notify();
  }

  Future<String> photoUrl(String path, {bool refresh = false}) async {
    final cached = _photoUrls[path];
    if (!refresh && cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.url;
    }
    final session = _session;
    final url = await _repository.signedPhotoUrl(path);
    _assertSession(session);
    _photoUrls[path] = (
      url: url,
      expires: DateTime.now().add(const Duration(seconds: 100)),
    );
    return url;
  }

  void _assertSession(int session) {
    if (_disposed || _userId == null || session != _session) {
      throw const AuthException('La sesión cambió. Abre de nuevo la pantalla.');
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _photoUrls.clear();
    super.dispose();
  }
}

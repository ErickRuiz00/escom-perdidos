import '../../core/constants/escom.dart';

enum ReportSort {
  newest('Más recientes'),
  oldest('Más antiguos'),
  eventDate('Fecha del suceso'),
  title('Nombre (A-Z)');

  const ReportSort(this.label);
  final String label;
}

/// Criterios de búsqueda, filtrado y orden del catálogo (RF2). Se aplican en
/// el servidor: el catálogo solo contiene hallazgos activos.
class ReportFilter {
  const ReportFilter({
    this.query = '',
    this.category,
    this.location,
    this.sort = ReportSort.newest,
    this.foundFrom,
    this.foundTo,
  });

  final String query;
  final ItemCategory? category;
  final String? location;
  final ReportSort sort;
  final DateTime? foundFrom;
  final DateTime? foundTo;

  /// Número de filtros activos (sin contar búsqueda ni orden), para el badge.
  int get activeCount => [
    category,
    location,
    if (foundFrom != null || foundTo != null) true,
  ].where((f) => f != null).length;

  /// Sin búsqueda, filtros ni orden distinto: el catálogo completo por fecha.
  bool get isDefault =>
      words.isEmpty && activeCount == 0 && sort == ReportSort.newest;

  /// Palabras de la búsqueda en minúsculas y sin acentos, como `search_text`.
  List<String> get words =>
      normalize(query).split(' ').where((w) => w.isNotEmpty).toList();

  ReportFilter copyWith({
    String? query,
    ItemCategory? Function()? category,
    String? Function()? location,
    ReportSort? sort,
    DateTime? Function()? foundFrom,
    DateTime? Function()? foundTo,
  }) {
    return ReportFilter(
      query: query ?? this.query,
      category: category != null ? category() : this.category,
      location: location != null ? location() : this.location,
      sort: sort ?? this.sort,
      foundFrom: foundFrom != null ? foundFrom() : this.foundFrom,
      foundTo: foundTo != null ? foundTo() : this.foundTo,
    );
  }

  ReportFilter clearFilters() => ReportFilter(query: query, sort: sort);

  @override
  bool operator ==(Object other) =>
      other is ReportFilter &&
      other.query == query &&
      other.category == category &&
      other.location == location &&
      other.sort == sort &&
      other.foundFrom == foundFrom &&
      other.foundTo == foundTo;

  @override
  int get hashCode =>
      Object.hash(query, category, location, sort, foundFrom, foundTo);

  static const _accents = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
  };

  /// Misma normalización que la columna `search_text` de `found_items`.
  static String normalize(String text) {
    var lower = text.toLowerCase();
    _accents.forEach((k, v) => lower = lower.replaceAll(k, v));
    return lower.trim();
  }
}

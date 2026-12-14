import 'package:escom_perdidos/core/constants/escom.dart';
import 'package:escom_perdidos/data/models/report_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normaliza la búsqueda igual que search_text', () {
    expect(const ReportFilter(query: '  AUDÍFONOS   Cafetería ').words, [
      'audifonos',
      'cafeteria',
    ]);
    expect(const ReportFilter(query: '   ').words, isEmpty);
    expect(ReportFilter.normalize('Pingüino ÚTIL'), 'pinguino util');
  });

  test(
    'cuenta filtros sin búsqueda ni orden y detecta el catálogo por defecto',
    () {
      expect(const ReportFilter().isDefault, isTrue);
      expect(const ReportFilter(query: ' ').isDefault, isTrue);
      expect(const ReportFilter(query: 'termo').isDefault, isFalse);
      expect(const ReportFilter(sort: ReportSort.title).isDefault, isFalse);
      final filter = ReportFilter(
        query: 'termo',
        category: ItemCategory.keys,
        location: 'Edificio 2',
        foundFrom: DateTime(2026),
        foundTo: DateTime(2026, 2),
      );
      expect(filter.activeCount, 3);
      expect(filter.clearFilters().activeCount, 0);
      expect(filter.clearFilters().query, 'termo');
    },
  );

  test('copyWith permite quitar filtros e igualdad por valor', () {
    const filter = ReportFilter(category: ItemCategory.keys, location: 'Baños');
    final cleared = filter.copyWith(category: () => null);
    expect(cleared.category, isNull);
    expect(cleared.location, 'Baños');
    expect(
      filter,
      const ReportFilter(category: ItemCategory.keys, location: 'Baños'),
    );
    expect(filter.hashCode, isNot(cleared.hashCode));
    expect(filter == cleared, isFalse);
  });
}

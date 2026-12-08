import '../../core/constants/escom.dart';

/// Reporte de un objeto perdido o encontrado dentro de la ESCOM.
class Report {
  const Report({
    required this.id,
    required this.userId,
    required this.type,
    required this.title,
    required this.description,
    required this.category,
    required this.location,
    required this.eventDate,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.photoPath,
    this.authorName,
    this.custody,
    this.photoObjectPath,
    this.prefectureAt,
  });

  final String id;
  final String userId;
  final ReportType type;
  final String title;
  final String description;
  final ItemCategory category;

  /// Lugar del campus (ver [Escom.locations]).
  final String location;

  /// Cuándo se perdió / encontró el objeto.
  final DateTime eventDate;
  final ReportStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? photoPath;

  /// Nombre del autor (se obtiene con un JOIN, no se guarda en la tabla).
  final String? authorName;
  final ItemCustody? custody;

  /// Ruta privada de Storage, nunca una URL firmada ni una ruta local.
  final String? photoObjectPath;

  /// Cuándo se declaró la entrega a Prefectura (lo fija la BD).
  final DateTime? prefectureAt;

  /// Días que una publicación en Prefectura sigue visible en el catálogo.
  static const prefectureDays = 60;

  bool get isActive => status == ReportStatus.active;
  bool get inPrefecture => custody == ItemCustody.prefecture;

  /// Último día en que el catálogo muestra una publicación en Prefectura.
  DateTime? get visibleUntil =>
      prefectureAt?.add(const Duration(days: prefectureDays));

  Report copyWith({
    ReportType? type,
    String? title,
    String? description,
    ItemCategory? category,
    String? location,
    DateTime? eventDate,
    ReportStatus? status,
    DateTime? updatedAt,
    String? photoPath,
    ItemCustody? custody,
    bool clearPhoto = false,
    bool clearRemotePhoto = false,
  }) {
    return Report(
      id: id,
      userId: userId,
      type: type ?? this.type,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      location: location ?? this.location,
      eventDate: eventDate ?? this.eventDate,
      status: status ?? this.status,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
      authorName: authorName,
      custody: custody ?? this.custody,
      photoObjectPath: clearRemotePhoto ? null : photoObjectPath,
      prefectureAt: prefectureAt,
    );
  }

  factory Report.fromRemote(Map<String, dynamic> row) => Report(
    id: row['id'] as String,
    userId: row['finder_id'] as String,
    type: ReportType.found,
    title: row['title'] as String,
    description: row['description'] as String,
    category: ItemCategory.values.byName(row['category'] as String),
    location: row['zone'] as String,
    eventDate: DateTime.parse(row['found_on'] as String),
    status: switch (row['status']) {
      'active' => ReportStatus.active,
      'withdrawn' => ReportStatus.withdrawn,
      'returned' => ReportStatus.returned,
      _ => throw const FormatException('Estado desconocido'),
    },
    custody: ItemCustody.values.byName(row['custody'] as String),
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
    photoObjectPath: row['photo_path'] as String?,
    prefectureAt: row['prefecture_at'] == null
        ? null
        : DateTime.parse(row['prefecture_at'] as String),
  );

  Map<String, dynamic> toRemote() => {
    'title': title.trim(),
    'category': category.name,
    'description': description.trim(),
    'found_on':
        '${eventDate.year.toString().padLeft(4, '0')}-${eventDate.month.toString().padLeft(2, '0')}-${eventDate.day.toString().padLeft(2, '0')}',
    'zone': location,
    'custody': custody?.name,
    'photo_path': photoObjectPath,
  };
}

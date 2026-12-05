/// Usuario registrado en la app.
class AppUser {
  const AppUser({
    required this.id,
    required this.name,
    required this.email,
    required this.provider,
    required this.createdAt,
    this.boleta,
    this.phone,
    this.avatarPath,
    this.avatarUrl,
    this.notificationsEnabled = true,
    this.darkMode = false,
  });

  final String id;
  final String name;
  final String email;

  /// `supabase` para cuentas remotas; `local`/`google` en datos heredados.
  final String provider;
  final DateTime createdAt;
  final String? boleta;
  final String? phone;

  /// Foto tomada/elegida en el dispositivo.
  final String? avatarPath;

  /// Foto remota del proveedor OAuth (si existe).
  final String? avatarUrl;
  final bool notificationsEnabled;
  final bool darkMode;

  bool get isGoogle => provider == 'google';

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  AppUser copyWith({
    String? name,
    String? boleta,
    String? phone,
    String? avatarPath,
    bool? notificationsEnabled,
    bool? darkMode,
  }) {
    return AppUser(
      id: id,
      name: name ?? this.name,
      email: email,
      provider: provider,
      createdAt: createdAt,
      boleta: boleta ?? this.boleta,
      phone: phone ?? this.phone,
      avatarPath: avatarPath ?? this.avatarPath,
      avatarUrl: avatarUrl,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      darkMode: darkMode ?? this.darkMode,
    );
  }
}

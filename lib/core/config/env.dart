/// Configuración de entorno inyectada en tiempo de compilación.
///
/// Ningún secreto ni llave se escribe en el código fuente (RNF2 - Seguridad).
/// Los valores se pasan con `--dart-define`, por ejemplo:
///
/// ```
/// flutter run --dart-define-from-file=supabase.dev.json
/// ```
class Env {
  Env._();

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  // Enable only after configuring custom SMTP and templates containing .Token.
  static const supabaseEmailOtpEnabled = bool.fromEnvironment(
    'SUPABASE_EMAIL_OTP_ENABLED',
  );
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  /// URL base del servicio de clima. Debe ser HTTPS.
  static const weatherBaseUrl = String.fromEnvironment(
    'WEATHER_BASE_URL',
    defaultValue: 'https://api.open-meteo.com/v1/forecast',
  );
}

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/errors/app_exception.dart';
import '../../core/config/env.dart';
import '../models/publication_photo.dart';
import '../models/user.dart';
import '../services/supabase_service.dart';
import '../services/auth_link_service.dart';

/// Supabase owns credentials, sessions, profiles and avatars.
class AuthRepository {
  AuthRepository({
    required SupabaseService supabase,
    this.emailOtpEnabled = Env.supabaseEmailOtpEnabled,
  }) : _supabase = supabase;

  static const avatarBucket = 'profile-avatars';
  static const _avatarUrlTtl = 60 * 60 * 24;
  final SupabaseService _supabase;
  final bool emailOtpEnabled;
  sb.SupabaseClient? _recoveryClient;

  Stream<sb.AuthState> get authChanges => _supabase.authChanges;

  Future<AppUser?> register({
    required String name,
    required String email,
    required String password,
    String? boleta,
  }) => _guard(() async {
    final response = await _supabase.client.auth.signUp(
      email: _email(email),
      password: password,
      emailRedirectTo: AuthLinkService.confirmationRedirect,
      data: {'name': name.trim(), 'boleta': _optional(boleta?.toUpperCase())},
    );
    // A registration request without a session must never open Home.
    if (response.session == null) return null;
    return _loadProfile(response.user!);
  });

  Future<AppUser> login(String email, String password) => _guard(() async {
    final response = await _supabase.client.auth.signInWithPassword(
      email: _email(email),
      password: password,
    );
    if (response.session == null || response.user == null) {
      throw const AuthException(
        'No se pudo abrir una sesión. Intenta de nuevo.',
      );
    }
    return _loadProfile(response.user!);
  });

  Future<AppUser> confirmEmail(String email, String code) => _guard(() async {
    _requireOtp();
    final response = await _supabase.client.auth.verifyOTP(
      email: _email(email),
      token: code.trim(),
      type: sb.OtpType.email,
    );
    if (response.session == null || response.user == null) {
      throw const AuthException(
        'No se pudo confirmar el correo. Solicita otro código.',
      );
    }
    return _loadProfile(response.user!);
  });

  Future<void> resendConfirmation(String email) => _guard(() async {
    await _supabase.client.auth.resend(
      email: _email(email),
      type: sb.OtpType.signup,
      emailRedirectTo: AuthLinkService.confirmationRedirect,
    );
  });

  Future<AppUser?> restoreSession() => _guard(() async {
    final client = _supabase.client;
    if (client.auth.currentSession == null) return null;
    if (client.auth.currentSession!.isExpired) {
      await client.auth.refreshSession();
    }
    final response = await client.auth.getUser();
    if (response.user == null) return null;
    return _loadProfile(response.user!);
  });

  Future<void> logout() => _guard(() async {
    await cancelPasswordRecovery();
    await _supabase.client.auth.signOut(scope: sb.SignOutScope.local);
  });

  Future<void> requestPasswordReset(String email) => _guard(() async {
    await _supabase.client.auth.resetPasswordForEmail(
      _email(email),
      redirectTo: AuthLinkService.recoveryRedirect,
    );
  });

  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) => _guard(() async {
    _requireOtp();
    // This session has no persistent storage and cannot open Home, even when
    // recovery is interrupted by closing the app before the password is saved.
    final recovery = _supabase.createRecoveryClient();
    try {
      final response = await recovery.auth.verifyOTP(
        email: _email(email),
        token: code.trim(),
        type: sb.OtpType.recovery,
      );
      if (response.session == null) {
        throw const AuthException('Código inválido o vencido. Solicita otro.');
      }
      await recovery.auth.updateUser(sb.UserAttributes(password: newPassword));
    } finally {
      try {
        await recovery.auth.signOut(scope: sb.SignOutScope.local);
      } catch (_) {
        // The temporary client has no persistent storage to clear.
      }
      await recovery.dispose();
    }
  });

  /// Validates standard Supabase email links with a non-persistent SDK client.
  /// Returns true only for a verified recovery session, never a Home session.
  Future<bool> openAuthLink(Uri uri) => _guard(() async {
    if (!AuthLinkService.supports(uri)) {
      throw const AuthException('Enlace de autenticación no válido.');
    }
    await cancelPasswordRecovery();
    final temporary = _supabase.createRecoveryClient();
    var keepForRecovery = false;
    try {
      final response = await temporary.auth.getSessionFromUrl(uri);
      final recovery =
          response.redirectType == 'recovery' ||
          response.redirectType == 'passwordRecovery';
      if (recovery != (uri.path == '/recovery') ||
          (!recovery &&
              !(uri.queryParameters.containsKey('code') &&
                  response.redirectType == null) &&
              response.redirectType != 'signup' &&
              response.redirectType != 'email')) {
        throw const AuthException('El enlace no corresponde a esta operación.');
      }
      if (response.session.user.emailConfirmedAt == null) {
        throw const AuthException('El correo todavía no está confirmado.');
      }
      // Remove any older app session before presenting a different account's link.
      await _supabase.client.auth.signOut(scope: sb.SignOutScope.local);
      if (recovery) {
        _recoveryClient = temporary;
        keepForRecovery = true;
      }
      return recovery;
    } finally {
      if (!keepForRecovery) await _disposeTemporary(temporary);
    }
  });

  Future<void> finishPasswordRecovery(String newPassword) => _guard(() async {
    final recovery = _recoveryClient;
    if (recovery == null || recovery.auth.currentSession == null) {
      throw const AuthException(
        'Abre un enlace de recuperación válido desde tu correo.',
      );
    }
    await recovery.auth.updateUser(sb.UserAttributes(password: newPassword));
    await cancelPasswordRecovery();
  });

  Future<void> cancelPasswordRecovery() async {
    final recovery = _recoveryClient;
    _recoveryClient = null;
    if (recovery != null) await _disposeTemporary(recovery);
  }

  Future<void> _disposeTemporary(sb.SupabaseClient temporary) async {
    try {
      await temporary.auth.signOut(scope: sb.SignOutScope.local);
    } catch (_) {
      // No persistent storage belongs to this temporary client.
    }
    await temporary.dispose();
  }

  void _requireOtp() {
    if (!emailOtpEnabled) {
      throw const AuthException(
        'Usa el enlace enviado por correo. '
        'Los códigos de autenticación requieren SMTP y plantillas configuradas.',
      );
    }
  }

  Future<void> changePassword({
    required String userId,
    required String currentPassword,
    required String newPassword,
  }) => _guard(() async {
    final client = _supabase.client;
    final current = client.auth.currentUser;
    if (current == null || current.id != userId || current.email == null) {
      throw const AuthException(
        'Vuelve a iniciar sesión para cambiar la contraseña.',
      );
    }
    // Verify the current password with a throwaway client: signing in again on
    // the app client would rotate its session and emit a new signedIn event.
    final verifier = _supabase.createRecoveryClient();
    try {
      await verifier.auth.signInWithPassword(
        email: current.email!,
        password: currentPassword,
      );
    } finally {
      await _disposeTemporary(verifier);
    }
    await client.auth.updateUser(sb.UserAttributes(password: newPassword));
  });

  Future<AppUser> updateProfile(AppUser user) => _guard(() async {
    final client = _supabase.client;
    if (client.auth.currentUser?.id != user.id) {
      throw const AuthException('La sesión no corresponde a este perfil.');
    }
    await client
        .from('profiles')
        .update({
          'name': user.name.trim(),
          'boleta': _optional(user.boleta?.toUpperCase()),
          'phone': _optional(user.phone),
          'notifications_enabled': user.notificationsEnabled,
          'dark_mode': user.darkMode,
        })
        .eq('id', user.id)
        .select('id')
        .single();
    return _loadProfile(client.auth.currentUser!);
  });

  /// Uploads a new avatar, links it to the profile and removes the old one.
  Future<AppUser> updateAvatar(String localPath) => _guard(() async {
    final client = _supabase.client;
    final uid = client.auth.currentUser?.id;
    if (uid == null) {
      throw const AuthException(
        'Vuelve a iniciar sesión para cambiar tu foto.',
      );
    }
    final photo = await PublicationPhoto.read(localPath);
    final path = '$uid/${photo.assetId}.${photo.extension}';
    final previous = await client
        .from('profiles')
        .select('avatar_path')
        .eq('id', uid)
        .maybeSingle();
    if (previous == null) {
      throw const StorageException('No existe tu perfil en Supabase.');
    }
    final oldPath = previous['avatar_path'] as String?;
    if (oldPath != path) {
      try {
        await client.storage
            .from(avatarBucket)
            .uploadBinary(
              path,
              photo.bytes,
              fileOptions: sb.FileOptions(
                contentType: photo.mimeType,
                upsert: false,
              ),
            );
      } on sb.StorageException catch (error) {
        // Retrying the same picture reuses the same content-derived path.
        if (error.statusCode != '409' && error.error != 'Duplicate') rethrow;
      }
      try {
        await client
            .from('profiles')
            .update({'avatar_path': path})
            .eq('id', uid)
            .select('id')
            .single();
      } catch (_) {
        await _removeAvatar(path);
        rethrow;
      }
      if (oldPath != null) await _removeAvatar(oldPath);
    }
    return _loadProfile(client.auth.currentUser!);
  });

  Future<void> _removeAvatar(String path) async {
    try {
      await _supabase.client.storage.from(avatarBucket).remove([path]);
    } catch (_) {
      // An orphaned file never turns a confirmed profile change into an error.
    }
  }

  Future<String?> _signedAvatarUrl(String? path) async {
    if (path == null) return null;
    try {
      return await _supabase.client.storage
          .from(avatarBucket)
          .createSignedUrl(path, _avatarUrlTtl);
    } catch (_) {
      return null; // The initials are shown instead of failing the login.
    }
  }

  Future<AppUser> _loadProfile(sb.User identity) async {
    final row = await _supabase.client
        .from('profiles')
        .select()
        .eq('id', identity.id)
        .maybeSingle();
    if (row == null) {
      throw const StorageException(
        'No existe tu perfil en Supabase. '
        'Pide al administrador ejecutar la migración de profiles.',
      );
    }
    final avatarPath = row['avatar_path'] as String?;
    return AppUser(
      id: identity.id,
      name: row['name'] as String,
      email: identity.email ?? '',
      provider: 'supabase',
      createdAt: DateTime.parse(identity.createdAt),
      boleta: row['boleta'] as String?,
      phone: row['phone'] as String?,
      avatarObjectPath: avatarPath,
      avatarUrl: await _signedAvatarUrl(avatarPath),
      notificationsEnabled: row['notifications_enabled'] as bool,
      darkMode: row['dark_mode'] as bool,
    );
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on sb.AuthException catch (e) {
      if (e.message == 'Code verifier could not be found in local storage.') {
        throw const AuthException(
          'Solicita el enlace desde este celular y vuelve a abrirlo aquí. '
          'Si ya confirmaste el correo, intenta iniciar sesión con tu contraseña.',
        );
      }
      // A newer request replaces the verifier, so links from older emails fail.
      // Expired links arrive as ?error=access_denied&error_code=otp_expired.
      if (const {
            'flow_state_not_found',
            'flow_state_expired',
            'bad_code_verifier',
          }.contains(e.code) ||
          (e.code == 'access_denied' && e.statusCode == 'otp_expired')) {
        throw AuthException(
          'Este enlace ya se usó, venció o no es el más reciente. '
          'Abre el último correo que recibiste o solicita un enlace nuevo.',
          cause: e,
        );
      }
      final message = switch (e.code) {
        'invalid_credentials' => 'Correo o contraseña incorrectos.',
        'email_not_confirmed' => 'Confirma tu correo antes de iniciar sesión.',
        'user_already_exists' ||
        'email_exists' => 'Ya existe una cuenta con ese correo.',
        'weak_password' =>
          'La contraseña no cumple los requisitos de seguridad.',
        'same_password' => 'Elige una contraseña diferente a la anterior.',
        'otp_expired' ||
        'otp_disabled' => 'Código inválido o vencido. Solicita otro.',
        'over_email_send_rate_limit' || 'over_request_rate_limit' =>
          'Espera un momento antes de solicitar otro correo o intentar de nuevo.',
        'email_address_invalid' => 'Escribe un correo electrónico válido.',
        'email_address_not_authorized' =>
          'El servicio de correo aún no permite '
              'este destinatario. El administrador debe configurar SMTP en Supabase.',
        'signup_disabled' => 'El registro está deshabilitado en Supabase.',
        'session_not_found' ||
        'refresh_token_not_found' ||
        'refresh_token_already_used' =>
          'Tu sesión venció. Vuelve a iniciar sesión.',
        _ =>
          'No se pudo completar la autenticación. Revisa tu conexión, '
              'el código recibido y vuelve a intentarlo.',
      };
      throw AuthException(message, cause: e);
    } on sb.PostgrestException catch (e) {
      throw StorageException(
        'No se pudo acceder a tu perfil en Supabase. '
        'Revisa la migración de profiles y sus políticas RLS.',
        cause: e,
      );
    } on sb.StorageException catch (e) {
      throw StorageException(
        'No se pudo guardar tu foto. Revisa tu conexión y reintenta.',
        cause: e,
      );
    } on http.ClientException catch (e) {
      throw NetworkException(
        'No hay conexión con Supabase. Revisa tu conexión a internet.',
        cause: e,
      );
    } on SocketException catch (e) {
      throw NetworkException(
        'No hay conexión con Supabase. Revisa tu conexión a internet.',
        cause: e,
      );
    } on TimeoutException catch (e) {
      throw NetworkException(
        'Supabase tardó demasiado en responder. Intenta de nuevo.',
        cause: e,
      );
    }
  }

  String _email(String value) => value.trim().toLowerCase();
  String? _optional(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();
}

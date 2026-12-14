import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notificaciones locales del sistema para los avisos que llegan mientras la
/// app está abierta o en segundo plano. No hay push: con la app cerrada, los
/// avisos se ven al volver a abrirla.
class NotificationService {
  NotificationService([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<void>.broadcast();
  bool _ready = false;
  bool _launchedFromTap = false;

  static const _channel = AndroidNotificationDetails(
    'escom_perdidos_avisos',
    'Avisos de recuperación',
    channelDescription: 'Solicitudes, mensajes privados y devoluciones',
    importance: Importance.high,
    priority: Priority.high,
  );
  static const _details = NotificationDetails(
    android: _channel,
    iOS: DarwinNotificationDetails(),
  );

  /// Se emite cuando la persona toca una notificación con la app abierta.
  Stream<void> get taps => _taps.stream;

  Future<void> init() async {
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (_) => _taps.add(null),
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      _launchedFromTap = launch?.didNotificationLaunchApp ?? false;
      _ready = true;
    } catch (e) {
      // Si el plugin falla (p. ej. en pruebas) la app sigue funcionando sin avisos.
      debugPrint('Notificaciones no disponibles: $e');
    }
  }

  /// Verdadero una sola vez si la app se abrió tocando una notificación.
  bool takeLaunchTap() {
    final value = _launchedFromTap;
    _launchedFromTap = false;
    return value;
  }

  /// Solicita el permiso (Android 13+ / iOS). Devuelve si fue concedido.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await ios?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// [key] identifica el aviso: repetirlo reemplaza la notificación anterior.
  Future<void> show({
    required String key,
    required String title,
    required String body,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: key.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: _details,
      );
    } catch (e) {
      debugPrint('No se pudo mostrar la notificación: $e');
    }
  }
}

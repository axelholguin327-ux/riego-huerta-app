// Notificaciones locales de alarmas.
//
// La app consulta las alarmas cada 30 s; cuando aparece una alarma activa
// nueva, muestra una notificación del sistema. (Las notificaciones push con
// la app cerrada requieren Firebase Cloud Messaging: siguiente fase.)
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/models.dart';

class AlarmNotifier {
  AlarmNotifier._();
  static final instance = AlarmNotifier._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _channel = AndroidNotificationDetails(
    'alarmas_riego',
    'Alarmas de riego',
    channelDescription: 'Alarmas del sistema de riego (humedad baja, etc.)',
    importance: Importance.high,
    priority: Priority.high,
  );

  Future<void> init() async {
    if (kIsWeb || _ready) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          windows: WindowsInitializationSettings(
            appName: 'Huerta Manzanos',
            appUserModelId: 'mx.huerta.HuertaManzanos',
            guid: '6f1d3c2e-7a4b-4f3e-9c8d-2b1a0e5f4d3c',
          ),
        ),
      );
      // Android 13+: pide permiso para mostrar notificaciones.
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      _ready = true;
    } catch (e) {
      debugPrint('Notificaciones no disponibles: $e');
    }
  }

  Future<void> showAlarm(AlarmItem a, String deviceName) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: a.id.hashCode & 0x7fffffff,
        title: 'Alarma: ${a.type}',
        body:
            '$deviceName · severidad ${a.severity.toLowerCase()}. Toca para revisar el riego.',
        notificationDetails: const NotificationDetails(
          android: _channel,
          windows: WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('No se pudo mostrar la notificación: $e');
    }
  }
}

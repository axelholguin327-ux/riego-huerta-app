// ESP32 simulado con el mismo protocolo BLE que el firmware 0.6.
// Lo usan las pruebas (test/ble_test.dart) y las capturas (integration_test).
import 'dart:async';
import 'dart:convert';

import 'package:huerta_manzanos/data/ble_link.dart';

/// ESP32 falso: responde como el firmware (sesión RFID para los comandos).
class FakeEsp32 implements BleLink {
  final _lines = StreamController<String>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final sent = <Map<String, dynamic>>[];
  bool session = false, v1 = false, v2 = false;
  String mode = 'auto';
  int threshold = 30;

  void _emit(Map<String, dynamic> m) =>
      scheduleMicrotask(() => _lines.add(jsonEncode(m)));

  void telemetry() => _emit({
    'type': 'telemetry',
    'temp_c': 24.6,
    'hum_amb': 50.2,
    'soil1': 45,
    'soil2': 50,
    'valve1': v1,
    'valve2': v2,
    'pump': v1 || v2,
    'mode': mode,
    'soil_threshold_pct': threshold,
    'manual_enabled': session,
    'session_s': session ? 300 : 0,
    'wifi': false,
  });

  /// Simula pasar una tarjeta por el lector RC522.
  void card(String uid, {bool authorized = true}) {
    if (authorized) {
      session = true;
      _emit({
        'type': 'event',
        'action': 'session_open',
        'source': 'rfid',
        'uid': uid,
        'ok': true,
      });
    } else {
      _emit({
        'type': 'event',
        'action': 'denied',
        'source': 'rfid',
        'uid': uid,
        'ok': false,
      });
    }
    telemetry();
  }

  void dropConnection() {
    session = false;
    _conn.add(false);
  }

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Stream<bool> get connection => _conn.stream;

  @override
  Future<void> send(String line) async {
    final m = jsonDecode(line) as Map<String, dynamic>;
    sent.add(m);
    if (m['method'] == 'getStatus') return telemetry();
    final res = <String, dynamic>{
      'type': 'rpc',
      'method': m['method'],
      'id': m['id'],
    };
    final p = (m['params'] as Map?) ?? const {};
    if (!session) {
      res.addAll({'ok': false, 'error': 'sin_autorizacion'});
    } else {
      switch (m['method']) {
        case 'setIrrigation':
          if (p['zone'] == 1) v1 = p['state'] as bool;
          if (p['zone'] == 2) v2 = p['state'] as bool;
        case 'setMode':
          mode = p['mode'] as String;
        case 'setThreshold':
          threshold = p['value'] as int;
      }
      res['ok'] = true;
    }
    _emit(res);
    telemetry();
  }

  @override
  Future<void> close() async {}
}

